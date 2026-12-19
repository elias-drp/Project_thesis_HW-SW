#Sizes the HDL design needs, extracted from the integer model.

import numpy as np

from .integer_model import accumulator_bits


def exponent_report(int_model):
    """For every PoT layer: how the weights use the exponent range (e = 0 is the largest weight)."""
    rows = []
    for layer in int_model.layers():
        if layer.method != 'pot':
            continue
        magnitude = np.abs(layer.weights)
        nonzero = magnitude > 0
        exponents = layer.emax - np.log2(magnitude[nonzero]).astype(np.int64)
        histogram = np.bincount(exponents, minlength=layer.emax + 1)
        scale_exp = np.round(np.log2(layer.s_w)).astype(np.int64) + layer.emax      # k of 2^k
        row = {'layer': layer.name, 'emax': layer.emax, 'zero_weights': float(1 - nonzero.mean()),
               'exp_used_min': int(exponents.min()), 'exp_used_max': int(exponents.max()),
               'span_used': int(exponents.max() - exponents.min()),
               'channel_scale_exp_min': int(scale_exp.min()), 'channel_scale_exp_max': int(scale_exp.max()),
               'requant_shift_min': int(layer.shift.min()), 'requant_shift_max': int(layer.shift.max())}
        row.update({f'count_e{e}': int(n) for e, n in enumerate(histogram)})
        rows.append(row)
    return rows


def accumulator_report(int_model, images):
    """Observed accumulator range on `images` versus the worst-case bound of the layer."""
    result = int_model.run(images)
    rows = []
    for step in int_model.steps:
        if 'layer' not in step:
            continue
        layer = step['layer']
        point = int_model.points[step['in']]
        x_max = max(abs(point.lo), abs(point.hi))
        axes = tuple(range(1, layer.weights.ndim))
        bound = int((np.abs(layer.weights).sum(axis=axes) * x_max + np.abs(layer.bias)).max())
        low, high = result['acc_range'][layer.name]
        rows.append({'layer': layer.name, 'observed_min': low, 'observed_max': high,
                     'observed_bits': accumulator_bits(max(-low, high)),
                     'worst_case_bound': bound, 'worst_case_bits': accumulator_bits(bound)})
    return rows


def width_breakdown(int_model):
    """Per layer: is the worst-case accumulator width set by the products or by the bias?

    'products only' ignores the bias, 'bias only' ignores the products. The channel that sets the
    worst case is listed with the width of its own products and bias. A bias width far above the
    products width means a channel with a tiny weight scale (a dead channel) sets the width.
    """
    rows = []
    for step in int_model.steps:
        if 'layer' not in step:
            continue
        layer = step['layer']
        point = int_model.points[step['in']]
        x_max = max(abs(point.lo), abs(point.hi))
        axes = tuple(range(1, layer.weights.ndim))
        products = np.abs(layer.weights).sum(axis=axes) * x_max      # per channel, without the bias
        bias = np.abs(layer.bias)
        worst = int((products + bias).argmax())
        rows.append({'layer': layer.name,
                     'products only (bits)': accumulator_bits(int(products.max())),
                     'bias only (bits)': accumulator_bits(int(bias.max())),
                     'worst case (bits)': accumulator_bits(int((products + bias).max())),
                     'worst channel': worst,
                     'its products (bits)': accumulator_bits(int(products[worst])),
                     'its bias (bits)': accumulator_bits(int(bias[worst]))})
    return rows


