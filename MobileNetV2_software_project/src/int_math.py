#Exact integer arithmetic of the hardware reference.

import numpy as np


def round_shift_right(acc, shift):
    """floor(acc / 2**shift + 0.5): arithmetic right shift with round-half-up.

    A negative `shift` is a left shift. Arrays broadcast. Exact while |acc| < 2**61.
    """
    acc = np.asarray(acc, dtype=np.int64)
    shift = np.asarray(shift, dtype=np.int64)
    left = np.clip(-shift, 0, 62)
    right = np.clip(shift, 0, 62)
    half = np.where(right > 0, np.left_shift(np.int64(1), np.maximum(right - 1, 0)), 0)
    out = np.right_shift(np.left_shift(acc, left) + half, right)
    return np.where(shift > 62, 0, out)


def quantize_multiplier(m):
    """Approximate a real multiplier m >= 0 as m0 / 2**shift with a 31-bit integer m0.

    Returns (m0, shift) with m0 in [2**30, 2**31) (or 0 if m == 0).
    """
    m = np.asarray(m, dtype=np.float64)
    mantissa, exponent = np.frexp(m)                      # m = mantissa * 2**exponent, 0.5 <= mantissa < 1
    m0 = np.round(mantissa * 2.0 ** 31).astype(np.int64)
    exponent = exponent.astype(np.int64)
    carry = m0 == 2 ** 31                                 # mantissa rounded up to 1.0
    m0 = np.where(carry, 2 ** 30, m0)
    exponent = np.where(carry, exponent + 1, exponent)
    return m0, 31 - exponent


def quantize_scalar(m):
    """Fixed-point multiplier of the int8_requant module: scalar = round(m * 2**31), always shifted right by 31.

    m must be in [0, 1) so that the scalar fits the hardware's signed ACC_WIDTH bits.
    Returns (scalar, shift) with shift = 31 for every element.
    """
    scalar = np.round(np.asarray(m, dtype=np.float64) * 2.0 ** 31).astype(np.int64)
    assert scalar.min() >= 0 and scalar.max() < 2 ** 31, 'multiplier must be below 1 (scalar < 2**31)'
    return scalar, np.full(scalar.shape, 31, np.int64)


def apply_multiplier(acc, scalar, shift):
    """round_half_up(acc * scalar / 2**shift) with int64 arithmetic only (needs |acc| < 2**31)."""
    return round_shift_right(np.asarray(acc, dtype=np.int64) * scalar, shift)


def scale_exponent(scale):
    """The integer n with scale == 2**n. Raises if `scale` is not an exact power of two."""
    scale = np.asarray(scale, dtype=np.float64)
    n = np.round(np.log2(scale))
    if not np.all(scale == 2.0 ** n):
        raise ValueError(f'scale {scale} is not a power of two')
    return n.astype(np.int64)


def align_add(a, na, b, nb, n_out):
    """Add int codes a (scale 2**na) and b (scale 2**nb); result has scale 2**n_out (rounded)."""
    m = min(na, nb)
    total = np.left_shift(np.asarray(a, np.int64), na - m) + np.left_shift(np.asarray(b, np.int64), nb - m)
    return round_shift_right(total, n_out - m)


def multiplier_add(a, scale_a, b, scale_b, scale_out):
    """Add int codes with arbitrary scales: out = round(a*scale_a/scale_out + b*scale_b/scale_out)."""
    ma, sa = quantize_multiplier(scale_a / scale_out)
    mb, sb = quantize_multiplier(scale_b / scale_out)
    s = int(max(sa, sb))
    total = np.asarray(a, np.int64) * (ma << (s - sa)) + np.asarray(b, np.int64) * (mb << (s - sb))
    return round_shift_right(total, s)


# --------------------------------------------------------------------------
# Integer convolution / matrix product (exact)
# --------------------------------------------------------------------------

def _exact_int(values_float64):
    """float64 -> int64, checking that every integer was held exactly (|value| < 2**53)."""
    assert np.abs(values_float64).max(initial=0) < 2.0 ** 53, 'accumulator too large for exact float64'
    return values_float64.astype(np.int64)


def conv2d_int(x, w, stride=1, padding=0, groups=1):
    """Integer 2-D convolution: x (N,C,H,W) int codes, w (O,C/groups,kh,kw) int codes -> int64 sums.

    The sums are evaluated in float64, which is exact because every partial sum is an integer
    below 2**53 (checked). Result is identical to an int64 loop, just much faster.
    """
    x = np.asarray(x, np.float64)
    w = np.asarray(w, np.float64)
    _, channels, _, _ = x.shape
    out_channels, group_channels, kh, kw = w.shape
    assert channels == group_channels * groups and out_channels % groups == 0
    if padding:
        x = np.pad(x, ((0, 0), (0, 0), (padding, padding), (padding, padding)))
    # NumPy accepts a tuple for `axis`; its type stub only lists a single int, hence the ignore.
    windows = np.lib.stride_tricks.sliding_window_view(x, (kh, kw), axis=(2, 3))[:, :, ::stride, ::stride]  # type: ignore
    if groups == channels == out_channels:                       # depthwise
        out = np.einsum('nchwij,cij->nchw', windows, w[:, 0])
    elif groups == 1:
        out = np.tensordot(windows, w, axes=([1, 4, 5], [1, 2, 3])).transpose(0, 3, 1, 2)
    else:
        raise NotImplementedError('only dense and depthwise convolutions are needed')
    return _exact_int(out)


def linear_int(x, w):
    """Integer matrix product: x (N,I) @ w(O,I).T -> int64 (exact, see conv2d_int)."""
    return _exact_int(np.asarray(x, np.float64) @ np.asarray(w, np.float64).T)
