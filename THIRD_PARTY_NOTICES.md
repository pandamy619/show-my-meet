# Third-party notices

## FluidAudio

`ShowMyMeet/Transcription/SpeechFeatures.swift`, `StreamWindow.swift` and `NemotronTranscriber.swift` follow the implementation of the Unified ASR models in [FluidAudio](https://github.com/FluidInference/FluidAudio) 0.18.8 by FluidInference, licensed under the [Apache License 2.0](LICENSES/FluidAudio-Apache-2.0.txt). They were rewritten and reduced for this app: one model, greedy decoding, no downloads and no network code.

## Nemotron Unified ASR 0.6B

The speech model is not part of this repository, but the built app carries it. It is NVIDIA's [nemotron-labs-unified-asr-0.6b](https://huggingface.co/nvidia/nemotron-labs-unified-asr-0.6b), [converted to Core ML](https://huggingface.co/FluidInference/nemotron-labs-unified-asr-0.6b-coreml) by FluidInference, under the OpenMDW License 1.1.

## pyannote Community-1

The voice models are not part of this repository, but the built app carries them: `Segmentation`, `FBank`, `Embedding`, `PldaRho` and `plda-parameters.json` of [speaker-diarization-coreml](https://huggingface.co/FluidInference/speaker-diarization-coreml). They are modified Core ML conversions by Fluid Inference of [pyannote/speaker-diarization-community-1](https://huggingface.co/pyannote/speaker-diarization-community-1) by pyannote, whose embedding model comes from [WeSpeaker](https://github.com/wenet-e2e/wespeaker) and whose PLDA parameters come from BUT Speech@FIT (Brno University of Technology), under [CC-BY-4.0](https://creativecommons.org/licenses/by/4.0/). Their notice is in the app as `SpeechModel/voices/NOTICE.md`. `ShowMyMeet/Speakers/VoiceTraits.swift` compares voices with the formulas of [VBx](https://github.com/BUTSpeechFIT/VBx) by BUT Speech@FIT; the code was written for this app.
