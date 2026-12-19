# Quantization-aware training (QAT) of MobileNetV2 with INT8 and power-of-two weights

Quantization-aware training of a pretrained CIFAR-100 MobileNetV2 (1.0x) with INT8 weights and
power-of-two (PoT) weights, both quantized per output channel. This is the software part of the
project thesis *Accuracy-Efficiency Trade-offs in Quantization of Convolutional Neural Networks from
a Hardware Perspective* (NTNU, TFE4580, December 2026). The MAC and requantization hardware is in
`MobileNetV2_hardware_project`.

Training on a laptop CPU is too slow, so the notebook also exists in a Google Colab version that runs
on a GPU. The notebook `pot_qat_hardware_*.ipynb` runs a hardware-faithful QAT: weights, biases and
every activation are quantized to integers, and an integer-only reference model is evaluated on the
same test images as the QAT model.

## How it works

1. **Fold BatchNorm** into the preceding convolution, so each conv has one weight and one bias.
2. **Fake-quantize** weights and activations during training: the forward pass uses quantized values,
   the backward pass ignores the rounding (straight-through estimator), so the model learns to live
   with the quantization.
   - INT8 weights: integers in [-127, 127] times a per-channel scale.
   - PoT weights: each weight is snapped to the nearest sign * 2^-e (times a per-channel power-of-two
     scale), with e in a chosen range (0-7 fits in 3 bits, 0-15 in 4 bits).
3. **Export an integer-only model** (integer weights, biases, requantization parameters and clipping
   limits) and measure its accuracy on the full test set.

All three models start from the same pretrained weights and seed and train for 10 epochs (Adam,
learning rate 1e-4, weight decay 1e-5, batch size 256). CIFAR-100 is split into 45,000 training and
5,000 validation images, there is no data augmentation, and every number below is measured on the
10,000 test images. The 5,000 validation images are not used for any reported number.

## Hardware-faithful models

| Tensor | Format |
| --- | --- |
| input image | int8 |
| after conv + ReLU6 | uint8 (clipped at 6.0) |
| after project conv / residual add | int8 |
| average pool | uint8 (sum of 4x4 window / 16, rounded) |
| weights | INT8 model: int8. PoT model: sign + exponent (first conv and classifier: int8) |
| bias | integer in accumulator units, at most 22 / 22 / 30 bits (INT8 / PoT 0-7 / PoT 0-15) |
| classifier output | accumulator = logits |

- **INT8 model:** activation scales are arbitrary floats. Requantization = multiply by a per-channel
  fixed-point scalar (`round(M * 2^31)`, M < 1), shift right by 31, round half up, clamp (the
  `int8_requant` module in the hardware project).
- **PoT model:** weight and activation scales are powers of two. Requantization = rounding right
  shift.
- The activation scales are chosen from the value range on 8 training batches (calibration) and then
  kept fixed during QAT. Rounding is round half up everywhere.
- The smallest per-channel weight range is limited to 1e-3 (`MIN_WEIGHT_RANGE` in `src/qat.py`).
  Without it, channels with almost only zero weights get a tiny scale and a huge integer bias, which
  made the accumulators much wider (34 bits for PoT 0-15 at the first attempt).

## Results

Seed 42, one training run per model, full CIFAR-100 test set (10,000 images).

| Model | Top-1, integer-only | Top-5, integer-only | Top-1, fake-quant | Top-1 before QAT |
| --- | --- | --- | --- | --- |
| FP32 baseline | 74.30 % | 93.04 % | | |
| INT8 | 73.72 % | 92.35 % | 73.69 % | 74.36 % |
| PoT exponents 0-7 | 71.34 % | 92.01 % | 71.34 % | 7.61 % |
| PoT exponents 0-15 | 72.09 % | 92.51 % | 72.09 % | 7.39 % |

- *Fake-quant* is the QAT model that is trained and evaluated in PyTorch; *integer-only* is the model
  exported from it and run with integer arithmetic only. These are the numbers to use.
- For the PoT models the two give identical accuracy. For INT8 they differ by 3 images in top-1
  (73.69 % and 73.72 %), which is expected: the float forward pass does not reproduce the 31-bit
  fixed-point multiplier of the INT8 requantizer bit for bit.
- "Before QAT" is the accuracy right after quantizing and calibrating, without training. The PoT models
  need the training to recover. INT8 is already at the FP32 level before training (74.36 %) and ends
  slightly lower after 10 epochs (73.69 %); the training top-1 accuracy is above 99 % (see
  `hw_int8_history.csv`).
- With 10,000 test images the standard error is about 0.44 percentage points for top-1, so differences
  of a few tenths between models are within the sampling noise. Each model was trained once, so the
  variation between training runs is not measured.

## Bit widths for the hardware

| Model | Accumulator, observed | Accumulator, worst case | Widest bias | Largest requantization shift | Hardware width |
| --- | --- | --- | --- | --- | --- |
| INT8 | 22 bits | 24 bits | 22 bits | | 24 bits |
| PoT 0-7 | 22 bits | 24 bits | 22 bits | 18 | 24 bits |
| PoT 0-15 | 30 bits | 31 bits | 30 bits | 26 | 32 bits |

- *Observed* is the largest accumulator seen in any of the 53 layers while the integer-only model ran
  over the 10,000 test images.
- *Worst case* is a bound from the sum of the absolute weights times the largest possible input code,
  plus the bias, for the widest layer. It holds for any input image.
- The hardware widths in the HDL are the observed widths plus two bits (24 / 24 / 32), so they also
  cover the worst-case bound of every layer.
- The numbers are for the models trained here. They are in `accumulator_widths.csv`; the layer-by-layer
  split between products and bias is in `width_breakdown_*.csv`.

## Sources

- The FP32 starting point is the pretrained `cifar100_mobilenetv2_x1_0` from
  [chenyaofo/pytorch-cifar-models](https://github.com/chenyaofo/pytorch-cifar-models), loaded with
  `torch.hub`. It was not trained here. Its published accuracy (74.20 % top-1) matches the 74.30 %
  measured here within 0.1 percentage points.
- Integer-only inference, BatchNorm folding and requantization with a fixed-point multiplier follow
  Jacob et al., *Quantization and Training of Neural Networks for Efficient Integer-Arithmetic-Only
  Inference* (CVPR 2018).
- The optimizer settings (Adam, learning rate 1e-4, weight decay 1e-5) are taken from the QAT code of
  Knudsen and Fagtun (NTNU master thesis, 2026). The quantization modules and the integer model were
  written for this project.

## Project layout

```
notebooks/pot_qat_hardware_colab.ipynb   Notebook for Google Colab (data and results on Google Drive)
notebooks/pot_qat_hardware_local.ipynb   Same notebook for your own computer
notebooks/figures.ipynb                  Standalone plots of the quantization levels (matplotlib only)
src/config.py                   Experiment settings (QATConfig) and seeding
src/data.py                     CIFAR-100 loaders and the pretrained FP32 model
src/evaluation.py               Top-1 / top-5 accuracy
src/qat.py                      BatchNorm folding, weight fake-quantization, QAT training loop
src/hw_quant.py                 Hardware-faithful fake quantization (weights, biases, activations)
src/hw_experiment.py            Trains or loads the hardware-faithful models
src/int_math.py                 Exact integer arithmetic (rounding shifts, multipliers, integer conv)
src/integer_model.py            Integer-only reference model and its accuracy
src/hw_report.py                Numbers for the hardware design (accumulator ranges, PoT exponent statistics)
tests/                          Checks of the integer arithmetic: python tests/test_int_math.py
```

Each colab/local pair is identical except for the first code cell (paths, Drive mount, dataset
download). If you change one, make the same change in the other.

## Dataset (not included)

The CIFAR-100 dataset is not stored in this repository (about 160 MB). It has to be downloaded before
the notebooks can run:

- **Local notebook:** nothing to do by hand. `DOWNLOAD_DATA = True` makes torchvision download
  CIFAR-100 into `data/` the first time (internet connection needed).
- **Colab notebook:** it does not download the data. Download the Python version of CIFAR-100 from
  https://www.cs.toronto.edu/~kriz/cifar.html, extract it so that `data/cifar-100-python/` exists, and
  upload it to Google Drive (see below).

## Running locally

```bash
pip install -r requirements.txt
jupyter notebook notebooks/pot_qat_hardware_local.ipynb
```

Run all cells. CIFAR-100 is downloaded into `data/` (see above) and the pretrained model comes from
`torch.hub` (`chenyaofo/pytorch-cifar-models`; Torch asks once whether to trust it).
A GPU is strongly recommended for the training cells.

## Running on Google Colab

1. Download and extract CIFAR-100 as described under "Dataset". Upload this folder to Google Drive
   as `MyDrive/colab_QAT`. It needs `src/` and the extracted dataset in `data/cifar-100-python/`.
2. Open `notebooks/pot_qat_hardware_colab.ipynb` in Colab and pick a GPU runtime.
3. Run all cells.

## Good to know

- **Results are saved and reused.** Trained models and CSVs go to `results/cifar100_qat_results/`
  locally, or `colab_QAT/cifar100_qat_results/` on Drive. The files from the runs used in the thesis
  are in `software_result_files/cifar100_qat_results/`. A rerun loads a checkpoint instead of
  retraining if its settings match; set `force_retrain=True` in the settings cell to retrain.
- **Reproducibility.** Training is seeded, but the order of evaluations and epochs also affects
  the random numbers (every pass over a data loader uses them), so the order in
  `run_all_hw_experiments` is deliberate. Different GPUs or PyTorch versions can still give slightly
  different numbers.
- **Quick test:** set `eval_limit` in the settings cell to a small number of batches.
