"""Checks of the integer reference math against exact Python big-integer / Fraction arithmetic.

Run with:  python tests/test_int_math.py   (numpy only, no torch needed)
"""
import os
import sys
from fractions import Fraction

import numpy as np

sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..'))
from src import int_math as im  # noqa: E402

rng = np.random.default_rng(0)


def exact_round(fraction):
    """floor(x + 1/2) for a Fraction."""
    return (fraction + Fraction(1, 2)).__floor__()


def test_round_shift_right():
    acc = rng.integers(-2 ** 40, 2 ** 40, 20000)
    shift = rng.integers(-5, 45, 20000)
    got = im.round_shift_right(acc, shift)
    for a, s, g in zip(acc, shift, got):
        assert g == exact_round(Fraction(int(a)) / Fraction(2) ** int(s)), (a, s, g)
    # ties round up, also for negative numbers
    assert im.round_shift_right(np.array([1, -1, 3, -3]), 1).tolist() == [1, 0, 2, -1]
    # huge shifts give 0
    assert im.round_shift_right(np.array([12345, -12345]), 70).tolist() == [0, 0]


def test_multiplier():
    for m in [1e-9, 0.00123, 0.01, 0.5, 0.7071, 0.999]:
        scalar, s = im.quantize_scalar(m)
        assert int(s) == 31 and 0 <= int(scalar) < 2 ** 31
        assert abs(int(scalar) / 2.0 ** 31 - m) <= 2.0 ** -32            # fixed-point resolution
        acc = rng.integers(-2 ** 27, 2 ** 27, 2000)
        got = im.apply_multiplier(acc, scalar, s)
        exact = [exact_round(Fraction(int(a) * int(scalar), 2 ** 31)) for a in acc]    # nearest, ties up
        assert got.tolist() == exact
    try:
        im.quantize_scalar(1.5)
        assert False, 'a multiplier >= 1 must be rejected'
    except AssertionError as error:
        assert 'below 1' in str(error)
    assert im.quantize_scalar(0.0)[0] == 0


def test_scale_exponent():
    assert im.scale_exponent(2.0 ** -5) == -5 and im.scale_exponent(1.0) == 0
    try:
        im.scale_exponent(0.3)
    except ValueError:
        return
    raise AssertionError('0.3 is not a power of two')


def test_align_add():
    a = rng.integers(-127, 128, 5000); b = rng.integers(-127, 128, 5000)
    for na, nb, no in [(-5, -5, -5), (-5, -7, -5), (-7, -4, -4), (-3, -6, -8), (-6, -6, -3)]:
        got = im.align_add(a, na, b, nb, no)
        for x, y, g in zip(a[:400], b[:400], got[:400]):
            real = Fraction(int(x)) * Fraction(2) ** na + Fraction(int(y)) * Fraction(2) ** nb
            assert g == exact_round(real / Fraction(2) ** no)


def test_multiplier_add():
    a = rng.integers(-127, 128, 5000); b = rng.integers(-127, 128, 5000)
    sa, sb, so = 0.0173, 0.0311, 0.0405
    got = im.multiplier_add(a, sa, b, sb, so)
    real = a * sa / so + b * sb / so
    assert np.all(np.abs(got - real) <= 0.5 + 1e-6)


def test_pot_layer_matches_fake_quant():
    """The shift formula used for PoT layers equals float fake quantization, bit for bit.

    A 1x1 'conv' (matrix product) with PoT weights sign*2**(k-e), int32 bias and a
    requantizing ReLU6 output, computed once in float64 (what the QAT model does) and once
    with integers only (what the hardware does).
    """
    cin, cout, emax = 64, 16, 7
    for trial in range(20):
        n_in, n_out = int(rng.integers(-7, -3)), int(rng.integers(-7, -3))
        k = rng.integers(-9, 1, cout)                       # per-channel scale exponent
        e = rng.integers(0, emax + 1, (cout, cin))
        sign = rng.choice([-1, 1], (cout, cin))
        x_codes = rng.integers(0, 256, (200, cin))           # uint8 input codes
        bias_real = rng.normal(0, 0.5, cout)

        # --- float64 'fake quant' path ---
        s_in, s_out = 2.0 ** n_in, 2.0 ** n_out
        w_q = sign * 2.0 ** (k[:, None] - e)
        s_w = 2.0 ** (k - emax)
        b_int = np.floor(bias_real / (s_in * s_w) + 0.5)
        b_q = b_int * s_in * s_w
        y = (x_codes * s_in) @ w_q.T + b_q
        y = np.clip(y, 0, 6)
        fake = np.clip(np.floor(y / s_out + 0.5), 0, min(255, np.floor(6 / s_out + 0.5)))

        # --- integer-only path ---
        w_int = sign * 2 ** (emax - e)
        acc = x_codes @ w_int.T + b_int.astype(np.int64)
        shift = n_out - n_in - k + emax
        out = im.round_shift_right(acc, shift[None, :])
        out = np.clip(out, 0, min(255, int(np.floor(6 / s_out + 0.5))))
        assert np.array_equal(fake.astype(np.int64), out), trial


def naive_conv(x, w, stride, padding, groups):
    n, c, h, wd = x.shape
    o, cg, kh, kw = w.shape
    xp = np.pad(x, ((0, 0), (0, 0), (padding, padding), (padding, padding)))
    ho, wo = (h + 2 * padding - kh) // stride + 1, (wd + 2 * padding - kw) // stride + 1
    out = np.zeros((n, o, ho, wo), np.int64)
    og = o // groups
    for ni in range(n):
        for oi in range(o):
            g = oi // og
            for yi in range(ho):
                for xi in range(wo):
                    patch = xp[ni, g * cg:(g + 1) * cg, yi * stride:yi * stride + kh, xi * stride:xi * stride + kw]
                    out[ni, oi, yi, xi] = int((patch.astype(np.int64) * w[oi].astype(np.int64)).sum())
    return out


def test_conv2d_int():
    for (c, o, k, stride, pad, groups) in [(3, 8, 3, 1, 1, 1), (6, 6, 3, 2, 1, 6), (8, 5, 1, 1, 0, 1), (4, 4, 3, 1, 1, 4)]:
        x = rng.integers(-127, 256, (2, c, 7, 7)); w = rng.integers(-128, 129, (o, c // groups, k, k))
        assert np.array_equal(im.conv2d_int(x, w, stride, pad, groups), naive_conv(x, w, stride, pad, groups))
    x = rng.integers(0, 256, (3, 10)); w = rng.integers(-127, 128, (4, 10))
    assert np.array_equal(im.linear_int(x, w), x.astype(np.int64) @ w.T.astype(np.int64))


if __name__ == '__main__':
    for name, fn in sorted(globals().items()):
        if name.startswith('test_') and callable(fn):
            fn(); print('ok', name)
