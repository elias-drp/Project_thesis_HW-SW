"""
These functions fake-quantizes the variables that are needed for the hardware inference model I try to implement in HDL.
During the forward pass, weights and activations use quantized values. During the backward pass, the straight-through estimator (STE) 
lets gradients pass through the rounding operation as though it were an identity function. This allows the floating-point parameters 
to be updated during training. The complete datapath is therefore simulated using floating-point values with quantization, 
rather than being computed entirely with integers, which is why it is called fake quantization.

Datatypes of quantized models (both PoT and INT8):
    input image     int8   (signed codes -127..127)
    conv + ReLU6    uint8  (codes 0..255, clipped at 6.0)
    project conv    int8   (linear output, signed)
    residual add    int8
    average pool    uint8  (sum of the 4x4 window / 16, rounded)
    classifier      accumulator = the logits (no output requantization)
"""

import math
from typing import cast

import numpy as np
import torch
import torch.nn.functional as F
from torch import nn

from .qat import MIN_WEIGHT_RANGE, SCALE_EXP_MAX, SCALE_EXP_MIN, fake_quant_weight, fold_batch_norms

MODES = ('quant', 'observe', 'float')   # see set_mode


# --------------------------------------------------------------------------
# Weights: codes * scale
# --------------------------------------------------------------------------

def weight_codes(w, method, emin=None, emax=None, per_tensor=False, pot_scale=False):
    w = w.detach()
    if per_tensor:
        amax = w.abs().amax().reshape((1,) * w.ndim)
    else:
        amax = w.abs().amax(dim=tuple(range(1, w.ndim)), keepdim=True)
    amax = amax.clamp_min(MIN_WEIGHT_RANGE)

    if method == 'int8':
        scale = amax / 127
        if pot_scale:
            scale = torch.pow(2.0, torch.ceil(torch.log2(scale)).clamp(SCALE_EXP_MIN, SCALE_EXP_MAX))
        codes = torch.round(w / scale).clamp(-127, 127)
    elif method == 'pot':
        assert not per_tensor, 'PoT weights use one scale per output channel'
        assert emin is not None and emax is not None, "method 'pot' needs emin and emax"
        quantized = fake_quant_weight(w, emin, emax)
        k = torch.ceil(torch.log2(amax)).clamp(SCALE_EXP_MIN, SCALE_EXP_MAX)
        scale = torch.pow(2.0, k - emax)
        codes = torch.round(quantized / scale)
    else:
        raise ValueError(f"Unknown quantization method: {method!r} (use 'int8' or 'pot')")
    return codes, scale


class QLayer(nn.Module):
    """A Conv2d or Linear whose weights and bias are fake-quantized.

    forward(x, s_in) expects `x` on the grid of the previous quantizer (scale `s_in`) and
    returns the real-valued layer output (before ReLU6 / output quantization).
    """

    def __init__(self, layer, method, emin=None, emax=None, per_tensor=False, pot_scale=False):
        super().__init__()
        assert isinstance(layer, (nn.Conv2d, nn.Linear)) and layer.bias is not None
        if isinstance(layer, nn.Conv2d):
            assert layer.padding_mode == 'zeros' and layer.dilation == (1, 1)
        self.layer = layer
        self.method, self.emin, self.emax = method, emin, emax
        self.per_tensor, self.pot_scale = per_tensor, pot_scale
        self.mode = 'quant'

    @property
    def bias(self):
        bias = self.layer.bias
        assert bias is not None
        return bias

    def codes_and_scale(self):
        return weight_codes(self.layer.weight, self.method, self.emin, self.emax,
                            self.per_tensor, self.pot_scale)

    def bias_codes(self, s_in):
        """int32 bias codes (as float64): round(bias / (s_in * s_w)) per output channel."""
        _, s_w = self.codes_and_scale()
        unit = s_in.double() * s_w.double().reshape(-1)
        return torch.floor(self.bias.detach().double() / unit + 0.5), unit

    def _run_layer(self, x, w, b):
        layer = self.layer
        if isinstance(layer, nn.Linear):
            return F.linear(x, w, b)
        return F.conv2d(x, w, b, layer.stride, layer.padding, layer.dilation, layer.groups)

    def forward(self, x, s_in):
        w, b = self.layer.weight, self.bias
        if self.mode == 'float':
            return self._run_layer(x, w, b)

        # Quantized values are computed in float64 (exact), then cast to x's dtype.
        # Straight-through estimator: forward = quantized value, backward = identity.
        codes, s_w = self.codes_and_scale()
        w_x = w.to(x.dtype)
        w_eff = (codes.double() * s_w.double()).to(x.dtype) + (w_x - w_x.detach())

        b_x = b.to(x.dtype)
        if self.mode == 'observe':
            b_eff = b_x                                    # scales are not known yet
        else:
            b_int, unit = self.bias_codes(s_in)
            b_eff = (b_int * unit).to(x.dtype) + (b_x - b_x.detach())
        return self._run_layer(x, w_eff, b_eff)


# --------------------------------------------------------------------------
# Activations: codes * scale
# --------------------------------------------------------------------------

class ActQuant(nn.Module):
    #Fake-quantizes activations to integer codes: value = code * scale.
    scale: torch.Tensor     

    def __init__(self, signed, pot, max_value=None):
        super().__init__()
        self.signed, self.pot, self.max_value = signed, pot, max_value
        self.qmin, self.qmax = (-127, 127) if signed else (0, 255)
        self.register_buffer('scale', torch.ones(()))
        self.mode = 'quant'
        self._maxima = []

    def upper_code(self, scale):
        """Largest code this quantizer can output (tensor)."""
        top = torch.full_like(scale, float(self.qmax))
        if self.max_value is None:
            return top
        return torch.minimum(top, torch.floor(self.max_value / scale + 0.5))

    def forward(self, x):
        if self.mode != 'quant':
            if self.mode == 'observe':
                seen = x.detach() if self.max_value is None else x.detach().clamp(0, self.max_value)
                self._maxima.append(float(seen.abs().max()))
            return x if self.max_value is None else x.clamp(0, self.max_value)

        scale = self.scale.to(x.dtype)
        v = torch.minimum((x / scale).clamp(min=self.qmin), self.upper_code(scale))
        codes = torch.floor(v + 0.5)
        return (codes.detach() + (v - v.detach())) * scale      # STE; zero gradient when clipped

    def finish_calibration(self):
        """Turn the observed maxima into a scale (mean of the per-batch maxima)."""
        top = float(np.mean(self._maxima))
        if self.max_value is not None:
            top = min(top, self.max_value)
        scale = max(top, 1e-6) / self.qmax
        if self.pot:
            scale = 2.0 ** math.ceil(math.log2(scale))
        self.scale.fill_(scale)
        self._maxima = []


# --------------------------------------------------------------------------
# The network
# --------------------------------------------------------------------------

class QBlock(nn.Module):
    def __init__(self, expand, dw, project, use_res, make_weights, make_act):
        super().__init__()
        self.expand = make_weights(expand) if expand is not None else None
        self.expand_q = make_act(False, 6.0) if expand is not None else None
        self.dw, self.dw_q = make_weights(dw), make_act(False, 6.0)
        self.project, self.project_q = make_weights(project), make_act(True, None)
        self.use_res = use_res
        self.add_q = make_act(True, None) if use_res else None

    @property
    def out_quant(self):
        quant = self.add_q if self.use_res else self.project_q
        assert quant is not None
        return quant

    def forward(self, x, s_in):
        y = x
        if self.expand is not None:
            assert self.expand_q is not None
            y = self.expand_q(self.expand(y, s_in))
            s_in = self.expand_q.scale
        y = self.dw_q(self.dw(y, s_in))
        y = self.project_q(self.project(y, self.dw_q.scale))
        if self.use_res:
            assert self.add_q is not None
            y = self.add_q(x + y)
        return y


class HWMobileNet(nn.Module):
    def __init__(self, stem, blocks, head, fc, dropout, make_act):
        super().__init__()
        self.input_q = make_act(True, None)
        self.stem, self.stem_q = stem, make_act(False, 6.0)
        self.blocks = nn.ModuleList(blocks)
        self.head, self.head_q = head, make_act(False, 6.0)
        self.pool_q = make_act(False, None)       # same scale as head_q, set after calibration
        self.dropout, self.fc = dropout, fc

    def forward(self, x):
        x = self.input_q(x)
        x = self.stem_q(self.stem(x, self.input_q.scale))
        scale = self.stem_q.scale
        for block in self.blocks:
            assert isinstance(block, QBlock)
            x = block(x, scale)
            scale = block.out_quant.scale
        x = self.head_q(self.head(x, scale))
        x = self.pool_q(x.mean(dim=(2, 3)))       # average pool: sum / (H*W), rounded to a uint8 code
        return self.fc(self.dropout(x), self.pool_q.scale)

    def act_quants(self):
        return [(name, m) for name, m in self.named_modules() if isinstance(m, ActQuant)]


def build_hw_model(model, method, emin, emax, pot_activations):  
    folded = fold_batch_norms(model)
    features = cast(nn.Sequential, folded.features)
    classifier = cast(nn.Sequential, folded.classifier)

    def conv_relu6(seq):
        assert isinstance(seq, nn.Sequential) and len(seq) == 3, f'unexpected block layout: {seq}'
        conv, folded_bn, relu = seq
        assert isinstance(conv, nn.Conv2d) and isinstance(folded_bn, nn.Identity), seq
        assert isinstance(relu, nn.ReLU6), f'expected ReLU6, found {type(relu).__name__}'
        return conv

    def weights(layer):
        return QLayer(layer, method, emin, emax)

    def make_act(signed, max_value):
        return ActQuant(signed, pot_activations, max_value)

    stem = QLayer(conv_relu6(features[0]), 'int8', pot_scale=pot_activations)
    head = weights(conv_relu6(features[-1]))

    blocks = []
    for block in features[1:-1]:
        *activated, project, folded_bn = cast(nn.Sequential, block.conv)
        assert isinstance(project, nn.Conv2d) and isinstance(folded_bn, nn.Identity), block
        assert len(activated) in (1, 2), 'expected [expand,] depthwise, project'
        convs = [conv_relu6(seq) for seq in activated]
        dw = convs[-1]
        use_res = dw.stride == (1, 1) and convs[0].in_channels == project.out_channels
        assert use_res == getattr(block, 'use_res_connect', use_res)
        blocks.append(QBlock(convs[0] if len(convs) == 2 else None, dw, project, use_res, weights, make_act))

    assert isinstance(classifier[-1], nn.Linear)
    fc = QLayer(classifier[-1], 'int8', per_tensor=True)
    dropout = classifier[0] if isinstance(classifier[0], nn.Dropout) else nn.Identity()
    return HWMobileNet(stem, blocks, head, fc, dropout, make_act)


# --------------------------------------------------------------------------
# Modes and calibration
# --------------------------------------------------------------------------

def set_mode(net, mode):
    assert mode in MODES
    for module in net.modules():
        if isinstance(module, (QLayer, ActQuant)):
            module.mode = mode

@torch.no_grad()
def calibrate(net, loader, device, num_batches=8):
    net.eval()
    set_mode(net, 'observe')
    for index, (x, _) in enumerate(loader):
        if index == num_batches:
            break
        net(x.to(device))
    for _, quant in net.act_quants():
        if quant is not net.pool_q:
            quant.finish_calibration()
    net.pool_q.scale.copy_(net.head_q.scale)
    net.pool_q._maxima = []
    set_mode(net, 'quant')
