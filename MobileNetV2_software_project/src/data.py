
from typing import cast
import torch
from torch import nn
from torch.utils.data import DataLoader
from torchvision import datasets, transforms

CIFAR100_MEAN = (0.5071, 0.4867, 0.4408) 
CIFAR100_STD = (0.2675, 0.2565, 0.2761)

def load_cifar100(data_root, download, validation_size, seed, batch_size, num_workers):
    transform = transforms.Compose([
        transforms.ToTensor(),
        transforms.Normalize(CIFAR100_MEAN, CIFAR100_STD),
    ])

    folder = data_root / 'cifar-100-python'
    if not download and (not (folder / 'train').is_file() or not (folder / 'test').is_file()):
        raise FileNotFoundError(f'CIFAR-100 files were not found under {folder}')

    train_full = datasets.CIFAR100(root=data_root, train=True, download=download, transform=transform)
    test_dataset = datasets.CIFAR100(root=data_root, train=False, download=download, transform=transform)

    train_dataset, validation_dataset = torch.utils.data.random_split(
        train_full,
        [len(train_full) - validation_size, validation_size],
        generator=torch.Generator().manual_seed(seed),
    )
    train_loader = DataLoader(train_dataset, batch_size=batch_size, shuffle=True,
                              num_workers=num_workers, pin_memory=True)
    test_loader = DataLoader(test_dataset, batch_size=batch_size, shuffle=False,
                             num_workers=num_workers, pin_memory=True)

    print('Training samples:', len(train_dataset))
    print('Validation samples:', len(validation_dataset))
    print('Test samples:', len(test_dataset))
    return train_loader, test_loader


def load_pretrained_model(checkpoint, device):
    model = cast(nn.Module, torch.hub.load(
        'chenyaofo/pytorch-cifar-models',
        'cifar100_mobilenetv2_x1_0',
        pretrained=not checkpoint.is_file(),
    )).eval()
    if checkpoint.is_file():
        model.load_state_dict(torch.load(checkpoint, map_location='cpu'))
    return model.to(device)
