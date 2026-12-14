#!/usr/bin/env python3
"""Converts the two MiniFASNet anti-spoofing networks (minivision-ai, Apache-2.0) into one
Core ML model. Only needed to rebuild Resources/Liveness.mlmodelc.

    pip install torch==2.5.1 coremltools==8.1 'numpy<2' pillow
    python convert-liveness.py <Silent-Face-Anti-Spoofing checkout> <out.mlpackage>

Inputs: "near" (2.7x the face box) and "wide" (4x), 80x80. Output "real": 0 = photo/screen, 1 = real face.
"""
import sys, os
import coremltools as ct
import numpy as np
import torch
from PIL import Image

src, dst = sys.argv[1:3]
sys.path.insert(0, src)
from src.model_lib.MiniFASNet import MiniFASNetV1SE, MiniFASNetV2  # noqa: E402


def load(make, name):
    net = make(conv6_kernel=(5, 5))
    path = os.path.join(src, "resources/anti_spoof_models", name)
    state = torch.load(path, map_location="cpu", weights_only=True)  # data only, never code
    net.load_state_dict({k.removeprefix("module.") if hasattr(k, "removeprefix") else k.replace("module.", "", 1): v for k, v in state.items()})
    return net.eval()


class Both(torch.nn.Module):
    def __init__(self):
        super().__init__()
        self.near = load(MiniFASNetV2, "2.7_80x80_MiniFASNetV2.pth")
        self.wide = load(MiniFASNetV1SE, "4_0_0_80x80_MiniFASNetV1SE.pth")

    def forward(self, near, wide):
        p = torch.softmax(self.near(near), 1) + torch.softmax(self.wide(wide), 1)
        return p[:, 1] / 2  # class 1 = real face


net = Both().eval()
x = torch.rand(1, 3, 80, 80) * 255
image = lambda n: ct.ImageType(name=n, shape=(1, 3, 80, 80), scale=1.0, color_layout=ct.colorlayout.BGR)
model = ct.convert(torch.jit.trace(net, (x, x)), inputs=[image("near"), image("wide")],
                   outputs=[ct.TensorType(name="real")], minimum_deployment_target=ct.target.macOS13,
                   compute_precision=ct.precision.FLOAT32)
model.short_description = "MiniFASNet V2 + V1SE face anti-spoofing (minivision-ai, Apache-2.0)"
model.save(dst)

rng = np.random.default_rng(0)
worst = 0.0
for _ in range(12):
    a, b = (np.asarray(Image.fromarray(rng.integers(0, 255, (6, 6, 3), dtype=np.uint8)).resize((80, 80), Image.BICUBIC)) for _ in range(2))
    t = [torch.from_numpy(v[:, :, ::-1].copy().transpose(2, 0, 1)[None]).float() for v in (a, b)]
    with torch.no_grad():
        want = float(net(*t))
    got = float(np.ravel(model.predict({"near": Image.fromarray(a), "wide": Image.fromarray(b)})["real"])[0])
    worst = max(worst, abs(want - got))
print(f"largest difference from the original: {worst:.5f}")
sys.exit(worst > 0.02)
