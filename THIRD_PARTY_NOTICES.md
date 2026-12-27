# Third-party notices

## FluidAudio

`ShowMyMeet/Transcription/SpeechFeatures.swift`, `StreamWindow.swift` and `NemotronTranscriber.swift` follow the implementation of the Unified ASR models in [FluidAudio](https://github.com/FluidInference/FluidAudio) 0.18.8 by FluidInference, licensed under the [Apache License 2.0](LICENSES/FluidAudio-Apache-2.0.txt). They were rewritten and reduced for this app: one model, greedy decoding, no downloads and no network code.

## Nemotron Unified ASR 0.6B

The speech model is not part of this repository, but the built app carries it. It is NVIDIA's [nemotron-labs-unified-asr-0.6b](https://huggingface.co/nvidia/nemotron-labs-unified-asr-0.6b), [converted to Core ML](https://huggingface.co/FluidInference/nemotron-labs-unified-asr-0.6b-coreml) by FluidInference, under the OpenMDW License 1.1.
