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
