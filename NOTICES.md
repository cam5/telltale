# Notices

## Parakeet TDT 0.6B v3 weights

Telltale can run NVIDIA's Parakeet TDT 0.6B v3 speech model (`nvidia/parakeet-tdt-0.6b-v3`) from a model folder the user
already has on disk. The weights are not part of this repository and Telltale does not download them.

- Model: Parakeet TDT 0.6B v3, (c) NVIDIA Corporation, https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3
- Licence: Creative Commons Attribution 4.0 International (CC-BY-4.0), https://creativecommons.org/licenses/by/4.0/
- The Core ML conversion that FluidAudio reads is published by FluidInference as
  `FluidInference/parakeet-tdt-0.6b-v3-coreml`, also under CC-BY-4.0. It is a conversion of the NVIDIA model;
  Telltale itself changes neither the weights nor the conversion.

## FluidAudio

Telltale links FluidAudio (https://github.com/FluidInference/FluidAudio), Apache-2.0, to load that folder.

## whisper.cpp, Whisper models and Silero VAD (transcription from Install Whisper)

Telltale.app carries a `whisper-cli` built from whisper.cpp v1.9.6, and the Silero VAD file, in its Resources. The Whisper
model is not part of the app: the Install button downloads it, only when the user clicks, into
`~/Library/Application Support/Telltale/models`.

- whisper.cpp, (c) 2023-2026 The ggml authors, MIT licence, https://github.com/ggml-org/whisper.cpp (`LICENSE` in the repo).
- Whisper models (`small.en` and `base.en`, quantised to Q5_1), (c) 2022 OpenAI, MIT licence, https://github.com/openai/whisper
  (`LICENSE`). The ggml files come from https://huggingface.co/ggerganov/whisper.cpp, whose model card is MIT too.
- Silero VAD v5.1.2, (c) Silero Team, MIT licence, https://github.com/snakers4/silero-vad. The ggml conversion comes from
  https://huggingface.co/ggml-org/whisper-vad (MIT per its model card).

MIT licence text, which applies to each of the three above with its own copyright line:

> Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated
> documentation files (the "Software"), to deal in the Software without restriction, including without limitation the
> rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit
> persons to whom the Software is furnished to do so, subject to the following conditions:
>
> The above copyright notice and this permission notice shall be included in all copies or substantial portions of the
> Software.
>
> THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE
> WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR
> COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR
> OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
