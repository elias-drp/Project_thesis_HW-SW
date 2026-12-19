
import pandas as pd
import torch

from .evaluation import evaluate
from .config import QATConfig
from .hw_quant import build_hw_model, calibrate
from .qat import SCALE_EXP_MAX, SCALE_EXP_MIN, train_qat

CALIBRATION_BATCHES = 8


def _metadata(config, label, method, emin, emax, pot_activations):
    return {
        'label': label,
        'architecture': 'CIFAR-100 MobileNetV2, hardware-faithful QAT',
        'method': method,
        'exponent_min': emin,
        'exponent_max': emax,
        'pot_activations': pot_activations,
        'scale_exponent_min': SCALE_EXP_MIN,
        'scale_exponent_max': SCALE_EXP_MAX,
        'qat_epochs': config.epochs,
        'calibration_batches': CALIBRATION_BATCHES,
        'seed': config.seed,
    }


def run_hw_experiment(config: QATConfig, model, train_loader, test_loader, results_root,
    key, label, method, emin, emax, pot_activations):
    
    device = config.device
    path = results_root / f'{key}.pt'
    expected = _metadata(config, label, method, emin, emax, pot_activations)

    net = build_hw_model(model, method, emin, emax, pot_activations).to(device).eval()

    if path.exists() and not config.force_retrain:
        data = torch.load(path, map_location='cpu', weights_only=False)
        if all(data.get('metadata', {}).get(k) == v for k, v in expected.items() if k != 'label'):
            net.load_state_dict(data['model_state_dict'])
            print('Loaded', path)
            return data, net
        print('Checkpoint configuration differs; retraining:', path)

    # 1. pick activation scales from a few training batches, 2. measure accuracy before training
    calibrate(net, train_loader, device, CALIBRATION_BATCHES)
    before = evaluate(net, test_loader, device, config.eval_limit)
    print(label, 'after calibration, before QAT:', before)

    # 3. fine-tune with everything fake-quantized, 4. measure again
    history = train_qat(net, train_loader, device, config.epochs, config.learning_rate,
                        config.weight_decay, label)
    metrics = evaluate(net, test_loader, device, config.eval_limit)

    data = {
        'model_state_dict': net.state_dict(),       # includes the activation scales
        'metadata': expected,
        'metrics': metrics,
        'metrics_before_qat': before,
        'history': history,
    }
    torch.save(data, path)
    pd.DataFrame(history).to_csv(results_root / f'{key}_history.csv', index=False)
    print('Saved', path)
    return data, net


def run_all_hw_experiments(config, model, train_loader, test_loader, results_root, experiments, run_qat=True):
    """Evaluate FP32, then every experiment: a list of (key, label, method, emin, emax, pot_activations).

    Returns (comparison DataFrame, dict of nets by key); the table is saved as hw_accuracy_comparison.csv.
    """
    rows = [{'model': 'FP32', **evaluate(model, test_loader, config.device, config.eval_limit)}]
    nets = {}
    if run_qat:
        for key, label, method, emin, emax, pot_activations in experiments:
            data, nets[key] = run_hw_experiment(config, model, train_loader, test_loader, results_root,
                                                key, label, method, emin, emax, pot_activations)
            rows.append({'model': label, **data['metrics'],
                         'top_1_before_qat': data['metrics_before_qat']['top_1']})
    comparison = pd.DataFrame(rows)
    comparison.to_csv(results_root / 'hw_accuracy_comparison.csv', index=False)
    return comparison, nets
