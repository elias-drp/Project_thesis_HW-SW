"""Checks of the QAT helpers in src/qat.py (needs torch; skipped when torch is not installed).

Run with:  python tests/test_qat_helpers.py
"""
import os
import sys
from typing import cast

sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..'))
try:
    import torch
    from torch import nn
except ImportError:
    print('skipped: torch is not installed')
    sys.exit(0)

from src.qat import SCALE_EXP_MAX, SCALE_EXP_MIN, fake_quant_weight, fold_batch_norms  # noqa: E402


def _with_statistics(batch_norm):
    """Give a BatchNorm non-trivial running statistics and affine parameters."""
    batch_norm.running_mean.uniform_(-1, 1)
    batch_norm.running_var.uniform_(0.5, 2)
    batch_norm.weight.data.uniform_(0.5, 1.5)
    batch_norm.bias.data.uniform_(-1, 1)


def test_fold_batch_norms_keeps_output():
    torch.manual_seed(0)
    net = nn.Sequential(
        nn.Conv2d(3, 8, 3, padding=1, bias=False), nn.BatchNorm2d(8), nn.ReLU6(),
        nn.Conv2d(8, 8, 3, padding=1, groups=8, bias=False), nn.BatchNorm2d(8),
    ).double()
    _with_statistics(net[1])
    _with_statistics(net[4])
    net.eval()
    x = torch.randn(2, 3, 8, 8, dtype=torch.double)

    folded = cast(nn.Sequential, fold_batch_norms(net))

    assert isinstance(folded[1], nn.Identity) and isinstance(folded[4], nn.Identity)
    assert isinstance(net[1], nn.BatchNorm2d), 'the original model must stay untouched'
    assert torch.allclose(net(x), folded(x), atol=1e-12)


def test_fake_quant_weight_is_power_of_two_with_ste_gradient():
    torch.manual_seed(1)
    emin, emax = 0, 7
    w = (torch.randn(6, 4, 3, 3, dtype=torch.double) * 0.1).requires_grad_()
    q = fake_quant_weight(w, emin, emax)

    amax = w.detach().abs().amax(dim=(1, 2, 3), keepdim=True)
    scale = 2.0 ** torch.ceil(torch.log2(amax)).clamp(SCALE_EXP_MIN, SCALE_EXP_MAX)
    allowed = torch.tensor([0.0] + [2.0 ** -e for e in range(emin, emax + 1)], dtype=torch.double)
    magnitudes = (q.detach().abs() / scale).reshape(-1, 1)
    assert (magnitudes - allowed).abs().min(dim=1).values.max() < 1e-12

    q.sum().backward()                       # straight-through: gradient of the sum is exactly 1
    assert w.grad is not None and torch.equal(w.grad, torch.ones_like(w))


if __name__ == '__main__':
    for name, fn in sorted(globals().items()):
        if name.startswith('test_') and callable(fn):
            fn(); print('ok', name)
