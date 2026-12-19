"""Quantization-aware training (QAT) helpers for the CIFAR-100 MobileNetV2 experiments.

    fold_batch_norms  - merge every BatchNorm into the Conv before it (PyTorch's fuse_conv_bn_eval)
    fake_quant_weight - snap a weight tensor to power-of-two values with a straight-through gradient
    train_qat         - fine-tune; the forward pass sees quantized values, the backward pass treats
                        quantization as identity (STE)

The model that is actually trained lives in hw_quant.py; it calls fake_quant_weight for its PoT weights.
"""

import copy

import torch
from torch import nn
from torch.nn.utils import fuse_conv_bn_eval

# Per-channel PoT scale = 2^k with k clamped to this range.
SCALE_EXP_MIN = -32
SCALE_EXP_MAX = 0

# Smallest per-channel weight range. A channel whose weights are all (almost) zero would otherwise get a
# degenerate scale, and its integer bias round(bias / (s_in * s_w)) would become astronomically large.
# About a third of the pretrained channels are like this.
# The accumulator width is set by this floor: the integer bias of such a channel needs about
# log2(bias / (s_in * floor)) bits, so a 10x larger floor saves about 3 bits (1e-4 gave 25 / 26 / 34 bits
# for INT8 / PoT 0-7 / PoT 0-15). Raising it makes channels with a largest weight below the floor
# slightly coarser, so check the integer-only accuracy after changing it.
MIN_WEIGHT_RANGE = 1e-3


# --------------------------------------------------------------------------
# BatchNorm folding
# --------------------------------------------------------------------------

def fold_batch_norms(model: nn.Module) -> nn.Module:
    """Return a copy of `model` (in eval mode) with every Conv2d + BatchNorm2d pair folded.

    A pair means a Conv2d immediately followed by a BatchNorm2d inside the same
    parent module. The pair is merged with torch.nn.utils.fuse_conv_bn_eval (the BatchNorm scale
    and shift are absorbed into the conv weight and bias). The BatchNorm is replaced by nn.Identity
    so layer names and positions stay the same, which keeps state_dict keys compatible.
    """
    model = copy.deepcopy(model).eval()
    for module in model.modules():
        children = list(module.named_children())
        for index in range(len(children) - 1):
            first_name, first = children[index]
            second_name, second = children[index + 1]
            if isinstance(first, nn.Conv2d) and isinstance(second, nn.BatchNorm2d):
                setattr(module, first_name, fuse_conv_bn_eval(first, second))
                setattr(module, second_name, nn.Identity())
    return model


# --------------------------------------------------------------------------
# Weight fake quantization
# --------------------------------------------------------------------------

def fake_quant_weight(w, emin, emax):
    """Snap `w` to power-of-two values per output channel and return it with a straight-through gradient.

    The per-channel scale is max|w| rounded up to a power of two (exponent in
    [SCALE_EXP_MIN, SCALE_EXP_MAX]); each weight is then snapped to the nearest value of the form
    sign * scale * 2^-e, where e is an integer in [emin, emax].
    """
    dims = tuple(range(1, w.ndim))
    amax = w.detach().abs().amax(dim=dims, keepdim=True).clamp_min(MIN_WEIGHT_RANGE)

    scale_exp = torch.ceil(torch.log2(amax)).clamp(SCALE_EXP_MIN, SCALE_EXP_MAX)
    pot_scale = torch.pow(2.0, scale_exp)
    exps = torch.arange(emin, emax + 1, device=w.device, dtype=w.dtype)
    mags = 2.0 ** (-exps)                           # candidate magnitudes 2^-e
    normalized = w.abs() / pot_scale
    idx = (normalized.unsqueeze(-1) - mags).abs().argmin(dim=-1)
    q = torch.sign(w) * (pot_scale * mags[idx])
    q = torch.where(w == 0, torch.zeros_like(q), q)

    # Straight-through estimator: forward value is q, gradient flows to w unchanged.
    return w + (q - w).detach()


# --------------------------------------------------------------------------
# Training
# --------------------------------------------------------------------------

def train_qat(qat_model, train_loader, device, epochs, learning_rate, weight_decay, label=''):
    """Fine-tune `qat_model` with Adam and a constant learning rate. Returns per-epoch history."""
    optimizer = torch.optim.Adam(qat_model.parameters(), lr=learning_rate, weight_decay=weight_decay)
    loss_fn = nn.CrossEntropyLoss()
    history = []

    for epoch in range(epochs):
        qat_model.train()
        loss_sum = correct = total = 0
        for x, y in train_loader:
            x, y = x.to(device), y.to(device)
            optimizer.zero_grad(set_to_none=True)
            logits = qat_model(x)
            loss = loss_fn(logits, y)
            loss.backward()
            optimizer.step()
            loss_sum += loss.detach().item() * y.numel()
            correct += logits.argmax(1).eq(y).sum().item()
            total += y.numel()
        row = {'epoch': epoch + 1, 'train_loss': loss_sum / total, 'train_top_1': correct / total}
        history.append(row)
        print(label, row)
    return history
