
import torch

# Function for top-1/top-5 accuracy evaluation
def evaluate(model, loader, device, limit=None):           
    """Return top-1, top-5 accuracy and sample count. `limit` caps the number of batches."""
    model.eval()
    top1 = top5 = total = batches = 0
    with torch.inference_mode():
        for inputs, targets in loader:
            inputs, targets = inputs.to(device), targets.to(device)
            logits = model(inputs)
            top1 += logits.argmax(1).eq(targets).sum().item()
            top5 += logits.topk(5, 1).indices.eq(targets[:, None]).any(1).sum().item()
            total += targets.numel()
            batches += 1
            if limit is not None and batches >= limit:
                break
    return {'top_1': top1 / total, 'top_5': top5 / total, 'samples': total}
