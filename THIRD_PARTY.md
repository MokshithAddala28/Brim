# Third-party components

## AuraFace v1 (downloaded only if you set up face recognition)

Face recognition network `glintr100.onnx` by fal, <https://huggingface.co/fal/AuraFace-v1>,
Apache License 2.0 (<https://www.apache.org/licenses/LICENSE-2.0>).
Brim uses the Core ML conversion made by FakeID for Mac (8-bit weights, otherwise unchanged).

## MiniFASNet (Silent-Face-Anti-Spoofing)

Two small networks by Minivision AI that tell photos and screens from real faces,
<https://github.com/minivision-ai/Silent-Face-Anti-Spoofing>, Apache License 2.0
(<https://www.apache.org/licenses/LICENSE-2.0>). **Changed:** combined and converted to Core ML.

## FakeID for Mac

Parts of Brim's face recognition, lock-screen practice, update signing and signing setup are adapted from
<https://github.com/dr-apple/fakeid-for-mac>:

MIT License

Copyright (c) 2026 dr-apple

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
