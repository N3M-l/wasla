#!/usr/bin/env python3
"""Convert official NAFNet-SIDD-width32 weights to Core ML fp16.

Model: NAFNet, "Simple Baselines for Image Restoration"
(Chen, Chu, Zhang, Sun — ECCV 2022), megvii-research/NAFNet,
MIT License, Copyright (c) 2022 megvii-model. Weights:
NAFNet-SIDD-width32.pth, SHA-256
89c70e808d1783b6c07911306e106aaf0d4f7f3da8c61078b99ff7f8929a26f4
(verified before conversion; the script refuses other files).

fp16 fix: the residual stream of the original weights exceeds
fp16 range (simulated fp16 PSNR 17 dB vs fp32). Scaling the
stream by s=1/8 (intro/beta/gamma/down-biases x s, ending / s,
LayerNorm eps x s^2) is mathematically exact in fp32
(max diff 0.0 on test tile) and gives fp16 PSNR 52.7 dB.

Usage: convert_nafnet.py NAFNet-SIDD-width32.pth OUT.mlpackage
Requires torch + coremltools (conversion only; the app itself
runs the bundled model fully offline).
"""
import hashlib
import sys

import torch
import torch.nn as nn

EXPECTED_SHA256 = (
    "89c70e808d1783b6c07911306e106aaf0d4f7f3da8c61078b99ff7f8929a26f4")
SCALE = 0.125
TILE = 640


class LayerNorm2d(nn.Module):
    def __init__(self, channels, eps=1e-6):
        super().__init__()
        self.weight = nn.Parameter(torch.ones(channels))
        self.bias = nn.Parameter(torch.zeros(channels))
        self.eps = eps

    def forward(self, x):
        mu = x.mean(dim=1, keepdim=True)
        var = ((x - mu) ** 2).mean(dim=1, keepdim=True)
        y = (x - mu) * torch.rsqrt(var + self.eps)
        return y * self.weight.view(1, -1, 1, 1) \
            + self.bias.view(1, -1, 1, 1)


class SimpleGate(nn.Module):
    def forward(self, x):
        a, b = x.chunk(2, dim=1)
        return a * b


class NAFBlock(nn.Module):
    def __init__(self, c):
        super().__init__()
        dw = c * 2
        self.conv1 = nn.Conv2d(c, dw, 1)
        self.conv2 = nn.Conv2d(dw, dw, 3, padding=1, groups=dw)
        self.conv3 = nn.Conv2d(c, c, 1)
        self.sca = nn.Sequential(
            nn.AdaptiveAvgPool2d(1), nn.Conv2d(c, c, 1))
        self.sg = SimpleGate()
        self.conv4 = nn.Conv2d(c, dw, 1)
        self.conv5 = nn.Conv2d(c, c, 1)
        self.norm1 = LayerNorm2d(c)
        self.norm2 = LayerNorm2d(c)
        self.beta = nn.Parameter(torch.zeros(1, c, 1, 1))
        self.gamma = nn.Parameter(torch.zeros(1, c, 1, 1))

    def forward(self, inp):
        x = self.norm1(inp)
        x = self.conv1(x)
        x = self.conv2(x)
        x = self.sg(x)
        x = x * self.sca(x)
        x = self.conv3(x)
        y = inp + x * self.beta
        x = self.conv4(self.norm2(y))
        x = self.sg(x)
        x = self.conv5(x)
        return y + x * self.gamma


class NAFNet(nn.Module):
    def __init__(self, width=32, enc_blocks=(2, 2, 4, 8),
                 middle_blocks=12, dec_blocks=(2, 2, 2, 2)):
        super().__init__()
        self.intro = nn.Conv2d(3, width, 3, padding=1)
        self.ending = nn.Conv2d(width, 3, 3, padding=1)
        self.encoders = nn.ModuleList()
        self.decoders = nn.ModuleList()
        self.ups = nn.ModuleList()
        self.downs = nn.ModuleList()
        chan = width
        for num in enc_blocks:
            self.encoders.append(
                nn.Sequential(*[NAFBlock(chan) for _ in range(num)]))
            self.downs.append(nn.Conv2d(chan, 2 * chan, 2, 2))
            chan *= 2
        self.middle_blks = nn.Sequential(
            *[NAFBlock(chan) for _ in range(middle_blocks)])
        for num in dec_blocks:
            self.ups.append(nn.Sequential(
                nn.Conv2d(chan, chan * 2, 1, bias=False),
                nn.PixelShuffle(2)))
            chan //= 2
            self.decoders.append(
                nn.Sequential(*[NAFBlock(chan) for _ in range(num)]))

    def forward(self, inp):
        x = self.intro(inp)
        encs = []
        for encoder, down in zip(self.encoders, self.downs):
            x = encoder(x)
            encs.append(x)
            x = down(x)
        x = self.middle_blks(x)
        for decoder, up, enc in zip(self.decoders, self.ups,
                                    reversed(encs)):
            x = up(x)
            x = x + enc
            x = decoder(x)
        return self.ending(x) + inp


def scaled_state_dict(sd, s=SCALE):
    d = {k: v.clone() for k, v in sd.items()}
    d["intro.weight"] *= s
    d["intro.bias"] *= s
    d["ending.weight"] /= s
    for k in d:
        if k.endswith((".beta", ".gamma")):
            d[k] *= s
        if k.startswith("downs.") and k.endswith(".bias"):
            d[k] *= s
    return d


def main():
    weights_path, out_path = sys.argv[1], sys.argv[2]
    digest = hashlib.sha256(open(weights_path, "rb").read()).hexdigest()
    if digest != EXPECTED_SHA256:
        raise SystemExit(f"weights SHA-256 mismatch: {digest}")
    sd = torch.load(weights_path, map_location="cpu",
                    weights_only=True)["params"]
    model = NAFNet()
    model.load_state_dict(scaled_state_dict(sd), strict=True)
    for module in model.modules():
        if isinstance(module, LayerNorm2d):
            module.eps = 1e-6 * SCALE * SCALE
    model.eval()

    import coremltools as ct
    example = torch.rand(1, 3, TILE, TILE)
    traced = torch.jit.trace(model, example)
    mlmodel = ct.convert(
        traced,
        inputs=[ct.TensorType(name="input",
                              shape=(1, 3, TILE, TILE))],
        outputs=[ct.TensorType(name="output")],
        convert_to="mlprogram",
        minimum_deployment_target=ct.target.iOS17,
        compute_precision=ct.precision.FLOAT16,
    )
    mlmodel.author = "Megvii (NAFNet authors); converted for Wasla"
    mlmodel.license = "MIT"
    mlmodel.short_description = (
        "NAFNet-SIDD-width32 AI denoise, fully on-device. "
        "MIT License, Copyright (c) 2022 megvii-model.")
    mlmodel.save(out_path)
    print("saved", out_path)


if __name__ == "__main__":
    main()
