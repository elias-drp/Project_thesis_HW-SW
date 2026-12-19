
import random
from dataclasses import dataclass
from typing import Optional

import numpy as np
import torch


@dataclass
class QATConfig:
    """Settings for the QAT experiments."""
    device: torch.device
    seed: int = 42
    epochs: int = 10
    learning_rate: float = 1e-4
    weight_decay: float = 1e-5
    eval_limit: Optional[int] = None   # None = full test set; an int caps the number of batches
    force_retrain: bool = False        # True ignores saved checkpoints and retrains


def set_seed(seed):
    random.seed(seed)
    np.random.seed(seed)
    torch.manual_seed(seed)
    if torch.cuda.is_available():
        torch.cuda.manual_seed_all(seed)
