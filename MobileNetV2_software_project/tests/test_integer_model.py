"""Checks of the integer interpreter on a small hand-built network (numpy only, no torch).

A reference "fake quant" forward pass in float64 is compared with IntegerModel.run:
PoT scales must agree bit for bit, arbitrary (INT8-style) scales almost always.
Run with:  python tests/test_integer_model.py
"""
import os
import sys

import numpy as np

sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..'))
from src import int_math as im  # noqa: E402
from src.integer_model import IntegerModel, IntLayer, QuantPoint, make_requant  # noqa: E402

rng = np.random.default_rng(1)


def build(pot):
    def scale(exp):                        # PoT: 2**exp, else a random float of similar size
        return 2.0 ** exp if pot else 2.0 ** exp * rng.uniform(0.6, 1.4)

    points = {'input_q': QuantPoint('input_q', scale(-5), -127, 127)}
    points['c_q'] = QuantPoint('c_q', scale(-4), -127, 127)
    points['d_q'] = QuantPoint('d_q', scale(-5), -127, 127)
    points['e_q'] = QuantPoint('e_q', scale(-4), -127, 127)
    s_f = scale(-6)
    points['f_q'] = QuantPoint('f_q', s_f, 0, int(min(255, np.floor(6 / s_f + 0.5))))
    points['pool_q'] = QuantPoint('pool_q', s_f, 0, 255)

    def layer(name, cin, cout, s_in, s_out, kind='conv', groups=1, k=1):
        shape = (cout, cin // groups, k, k) if kind == 'conv' else (cout, cin)
        s_w = np.array([scale(-int(rng.integers(5, 9))) for _ in range(cout)])
        weights = rng.integers(-127, 128, shape)
        bias = rng.integers(-3000, 3000, cout)
        lay = IntLayer(name, kind, 'int8', weights, bias, s_in, s_w, padding=k // 2, groups=groups)
        if s_out is not None:
            for key, value in make_requant(s_in, s_w, s_out).items():
                setattr(lay, key, value)
        return lay

    P = points
    steps = [
        {'op': 'input', 'out': 'input_q'},
        {'op': 'conv', 'layer': layer('c', 3, 8, P['input_q'].scale, P['c_q'].scale, k=3), 'in': 'input_q', 'out': 'c_q'},
        {'op': 'conv', 'layer': layer('d', 8, 8, P['c_q'].scale, P['d_q'].scale, groups=8, k=3), 'in': 'c_q', 'out': 'd_q'},
        {'op': 'add', 'x': 'c_q', 'y': 'd_q', 'out': 'e_q'},
        {'op': 'conv', 'layer': layer('f', 8, 16, P['e_q'].scale, P['f_q'].scale), 'in': 'e_q', 'out': 'f_q'},
        {'op': 'pool', 'in': 'f_q', 'out': 'pool_q'},
        {'op': 'fc', 'layer': layer('fc', 16, 10, P['pool_q'].scale, None, kind='fc'), 'in': 'pool_q', 'out': None},
    ]
    return IntegerModel(steps, points)


def reference(model, images):
    """Float64 fake-quant forward pass using the same weight codes."""
    P = model.points
    q = lambda v, p: np.clip(np.floor(v / p.scale + 0.5), p.lo, p.hi) * p.scale
    x = q(images, P['input_q'])
    out = {}
    for step in model.steps[1:]:
        op = step['op']
        if op in ('conv', 'fc'):
            lay = step['layer']
            w = lay.weights * lay.s_w.reshape((-1,) + (1,) * (lay.weights.ndim - 1))
            unit = lay.s_in * lay.s_w
            if op == 'conv':
                y = im.conv2d_int(np.rint(x / lay.s_in), lay.weights, 1, lay.padding, lay.groups) * unit.reshape(1, -1, 1, 1)
                y = y + lay.bias.reshape(1, -1, 1, 1) * unit.reshape(1, -1, 1, 1)
            else:
                y = im.linear_int(np.rint(x / lay.s_in), lay.weights) * unit + lay.bias * unit
                return out, y / unit
            x = out[step['out']] = q(y, P[step['out']])
        elif op == 'add':
            x_in = out[step['x']]
            x = out[step['out']] = q(x_in + x, P[step['out']])
        elif op == 'pool':
            x = out[step['out']] = q(x.mean(axis=(2, 3)), P[step['out']])
    raise AssertionError


def run(pot):
    model = build(pot)
    images = rng.normal(0, 1.2, (16, 3, 8, 8))
    result = model.run(images)
    fake, fake_logits = reference(model, images)
    bad = 0
    for name, codes in result['points'].items():
        ref = np.rint(fake[name] / model.points[name].scale).astype(np.int64) if name in fake else None
        if ref is not None:
            bad += int((codes != ref).sum())
    logits_bad = int((result['logits'] != np.rint(fake_logits)).sum())
    return bad, logits_bad, sum(c.size for c in result['points'].values())


def test_pot_is_bit_exact():
    for _ in range(5):
        bad, logits_bad, _ = run(pot=True)
        assert bad == 0 and logits_bad == 0, (bad, logits_bad)


def test_int8_scales_nearly_exact():
    total = bad_total = 0
    for _ in range(5):
        bad, logits_bad, total_codes = run(pot=False)
        bad_total += bad + logits_bad
        total += total_codes
    assert bad_total / total < 1e-3, (bad_total, total)


def test_requant_kinds():
    assert make_requant(2.0 ** -5, np.array([2.0 ** -7]), 2.0 ** -4)['requant'] == 'shift'
    assert make_requant(0.03, np.array([2.0 ** -7]), 2.0 ** -4)['requant'] == 'mult'


def test_accumulator_report():
    from src import hw_report
    model = build(pot=True)
    images = rng.normal(0, 1.2, (4, 3, 8, 8))
    acc = hw_report.accumulator_report(model, images)
    assert all(r['observed_bits'] <= r['worst_case_bits'] for r in acc)


if __name__ == '__main__':
    for name, fn in sorted(globals().items()):
        if name.startswith('test_') and callable(fn):
            fn(); print('ok', name)
