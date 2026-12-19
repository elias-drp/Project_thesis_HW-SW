"""Integer-only reference of the hardware-faithful MobileNetV2 (numpy, int64).

`export_integer_model(net)` reads a trained `hw_quant.HWMobileNet` and extracts exactly what the
chip stores: integer weight codes, int32 biases, requantization shifts (PoT model) or
multiplier+shift pairs (INT8 model), and the clipping limits of every activation.
`IntegerModel.run` then computes the network with integer arithmetic only.
"""

from dataclasses import dataclass, field

import numpy as np

from . import int_math as im


@dataclass
class QuantPoint:
    """An activation quantizer: value = code * scale, code in [lo, hi]."""
    name: str
    scale: float
    lo: int
    hi: int


@dataclass
class IntLayer:
    """A conv / fully connected layer as the hardware sees it."""
    name: str
    kind: str                       # 'conv' or 'fc'
    method: str                     # weight format: 'int8' or 'pot'
    weights: np.ndarray             # int64 codes. PoT: sign * 2^(emax - e), the chip stores sign and e
    bias: np.ndarray                # int64, unit = s_in * s_w (int32 for INT8 / PoT 0-7, wider for PoT 0-15)
    s_in: float
    s_w: np.ndarray                 # per-output-channel weight scale (float64)
    stride: int = 1
    padding: int = 0
    groups: int = 1
    emax: int = 0
    requant: str = ''               # 'shift' (acc >> shift) or 'mult' ((acc * m0) >> 31, rounded half up); '' for fc
    shift: np.ndarray = field(default_factory=lambda: np.zeros(0, np.int64))
    m0: np.ndarray = field(default_factory=lambda: np.zeros(0, np.int64))


# --------------------------------------------------------------------------
# Export from the QAT model
# --------------------------------------------------------------------------

def _is_power_of_two(values):
    values = np.asarray(values, np.float64)
    return bool(np.all(values == 2.0 ** np.round(np.log2(values))))


def make_requant(s_in, s_w, s_out):
    """Requantization of an accumulator in units s_in*s_w[c] to codes of scale s_out.

    All three scales powers of two -> 'shift' (a rounding right shift per channel).
    Otherwise -> 'mult': the int8_requant module: (acc * scalar) >> 31, rounded half up,
    where scalar = round(s_in * s_w[c] / s_out * 2^31) is stored in `m0`.
    """
    s_w = np.asarray(s_w, np.float64)
    if _is_power_of_two([s_in, s_out]) and _is_power_of_two(s_w):
        shift = im.scale_exponent(s_out) - im.scale_exponent(s_in) - im.scale_exponent(s_w)
        assert shift.min() >= -24, 'requantization would need a very large left shift'
        return {'requant': 'shift', 'shift': shift, 'm0': np.zeros_like(shift)}
    m0, shift = im.quantize_scalar(s_in * s_w / s_out)
    return {'requant': 'mult', 'shift': shift, 'm0': m0}


def export_integer_model(net):
    """Extract an `IntegerModel` from a trained, calibrated `HWMobileNet`."""
    quants = dict(net.act_quants())
    points = {}
    for name, quant in quants.items():
        scale = quant.scale.double()
        points[name] = QuantPoint(name, float(scale), quant.qmin, int(quant.upper_code(scale)))

    def layer_of(name, qlayer, in_name, out_name):
        codes, s_w = qlayer.codes_and_scale()
        codes = codes.cpu().numpy()
        assert np.array_equal(codes, np.round(codes)), 'weight codes must be integers'
        torch_layer = qlayer.layer
        kind = 'fc' if codes.ndim == 2 else 'conv'
        bias, _ = qlayer.bias_codes(quants[in_name].scale)
        bias = bias.cpu().numpy().astype(np.int64)
        # The bias is added to the accumulator, so it needs the accumulator's width (at most 22 / 22 / 30 bits for INT8 / PoT 0-7 / PoT 0-15).
        worst = int(np.abs(bias).argmax())
        assert np.abs(bias).max() < 2 ** 47, (
            f'{name}: bias does not fit into 48 bits (channel {worst}: bias code {int(bias[worst])}, '
            f'weight scale {float(s_w.double().reshape(-1)[min(worst, s_w.numel() - 1)]):.3e}, '
            f'input scale {float(quants[in_name].scale):.3e})')
        s_w = np.broadcast_to(s_w.double().reshape(-1).cpu().numpy(), (codes.shape[0],)).copy()
        layer = IntLayer(
            name=name, kind=kind, method=qlayer.method, weights=codes.astype(np.int64), bias=bias,
            s_in=points[in_name].scale, s_w=s_w, emax=qlayer.emax or 0,
            stride=torch_layer.stride[0] if kind == 'conv' else 1,
            padding=torch_layer.padding[0] if kind == 'conv' else 0,
            groups=torch_layer.groups if kind == 'conv' else 1)
        if out_name is not None:
            for key, value in make_requant(layer.s_in, s_w, points[out_name].scale).items():
                setattr(layer, key, value)
        return {'op': kind, 'layer': layer, 'in': in_name, 'out': out_name}

    steps = [{'op': 'input', 'out': 'input_q'},
             layer_of('stem', net.stem, 'input_q', 'stem_q')]
    previous = 'stem_q'
    for index, block in enumerate(net.blocks):
        prefix = f'blocks.{index}.'
        current = previous
        if block.expand is not None:
            steps.append(layer_of(prefix + 'expand', block.expand, current, prefix + 'expand_q'))
            current = prefix + 'expand_q'
        steps.append(layer_of(prefix + 'dw', block.dw, current, prefix + 'dw_q'))
        steps.append(layer_of(prefix + 'project', block.project, prefix + 'dw_q', prefix + 'project_q'))
        current = prefix + 'project_q'
        if block.use_res:
            steps.append({'op': 'add', 'x': previous, 'y': current, 'out': prefix + 'add_q'})
            current = prefix + 'add_q'
        previous = current
    steps.append(layer_of('head', net.head, previous, 'head_q'))
    steps.append({'op': 'pool', 'in': 'head_q', 'out': 'pool_q'})
    steps.append(layer_of('fc', net.fc, 'pool_q', None))
    return IntegerModel(steps, points)


# --------------------------------------------------------------------------
# Integer forward pass
# --------------------------------------------------------------------------

def _clip(codes, point):
    return np.clip(codes, point.lo, point.hi)


class IntegerModel:
    """The whole network as integer operations (see module docstring)."""

    def __init__(self, steps, points):
        self.steps, self.points = steps, points

    def layers(self):
        return [s['layer'] for s in self.steps if 'layer' in s]

    def _requantize(self, acc, layer):
        shape = (1, -1) + (1,) * (acc.ndim - 2)
        shift = layer.shift.reshape(shape)
        if layer.requant == 'shift':
            return im.round_shift_right(acc, shift)
        return im.apply_multiplier(acc, layer.m0.reshape(shape), shift)

    def _add(self, x, y, out):
        px, py, po = self.points[x], self.points[y], self.points[out]
        if _is_power_of_two([px.scale, py.scale, po.scale]):
            exps = [int(im.scale_exponent(p.scale)) for p in (px, py, po)]
            return lambda a, b: im.align_add(a, exps[0], b, exps[1], exps[2])
        return lambda a, b: im.multiplier_add(a, px.scale, b, py.scale, po.scale)

    def run(self, images):
        """Run integer-only inference on float images (N,3,H,W) (only the input is quantized from float).

        Returns {'logits': int64 (N,classes), 'points': name -> codes,
                 'acc_max': layer -> max |acc|, 'acc_range': layer -> (min, max)}.
        The accumulators include the bias and are taken before requantization.
        """
        values, acc_max, acc_range = {}, {}, {}
        logits = None
        for step in self.steps:
            op = step['op']
            if op == 'input':
                point = self.points['input_q']
                values['input_q'] = _clip(np.floor(np.asarray(images, np.float64) / point.scale + 0.5),
                                          point).astype(np.int64)
            elif op in ('conv', 'fc'):
                layer = step['layer']
                x = values[step['in']]
                if op == 'conv':
                    acc = im.conv2d_int(x, layer.weights, layer.stride, layer.padding, layer.groups)
                    acc = acc + layer.bias.reshape(1, -1, 1, 1)
                else:
                    acc = im.linear_int(x, layer.weights) + layer.bias
                acc_max[layer.name] = int(np.abs(acc).max())
                acc_range[layer.name] = (int(acc.min()), int(acc.max()))
                if op == 'fc':
                    logits = acc
                else:
                    values[step['out']] = _clip(self._requantize(acc, layer), self.points[step['out']])
            elif op == 'add':
                total = self._add(step['x'], step['y'], step['out'])(values[step['x']], values[step['y']])
                values[step['out']] = _clip(total, self.points[step['out']])
            elif op == 'pool':
                x = values[step['in']]
                window = x.shape[2] * x.shape[3]
                assert window & (window - 1) == 0, 'pooling window must be a power of two (shift)'
                pooled = (2 * x.sum(axis=(2, 3)) + window) // (2 * window)       # floor(sum/window + 0.5)
                values[step['out']] = _clip(pooled, self.points[step['out']])
        return {'logits': logits, 'points': values, 'acc_max': acc_max, 'acc_range': acc_range}


def accumulator_bits(acc_max):
    """Signed bits needed for the largest accumulator magnitude."""
    return int(acc_max).bit_length() + 1


# --------------------------------------------------------------------------
# Accuracy of the integer model
# --------------------------------------------------------------------------


def integer_accuracy(int_model, loader, max_images=2000):
    """Top-1 and top-5 accuracy of the integer-only model on the first `max_images` images of `loader`.

    Returns (top_1, top_5, number of images, {layer name: largest |accumulator| seen}).
    """
    top1 = top5 = total = 0
    acc_max = {}
    for images, labels in loader:
        result = int_model.run(images.numpy())
        labels = labels.numpy()
        logits = result['logits']
        top1 += int((logits.argmax(1) == labels).sum())
        top5 += int((np.argsort(logits, axis=1)[:, -5:] == labels[:, None]).any(axis=1).sum())
        total += len(labels)
        for name, value in result['acc_max'].items():
            acc_max[name] = max(acc_max.get(name, 0), value)
        if total >= max_images:
            break
    return top1 / total, top5 / total, total, acc_max
