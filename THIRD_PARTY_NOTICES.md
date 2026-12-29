# Third-party notices

## GigaAM v4

The speech model is not part of this repository, but the built app carries it. It is `v4_rnnt` of [GigaAM](https://github.com/salute-developers/GigaAM) by Salute Developers, under the [MIT License](LICENSES/GigaAM-MIT.txt), which the app carries as `SpeechModel/speech/LICENSE.txt`. `scripts/convert_speech_model.py` converts it to Core ML with 8-bit weights; the streaming encoder in the script and `ShowMyMeet/Transcription/SpeechFeatures.swift` follow the authors' code.

## pyannote Community-1

The voice models are not part of this repository, but the built app carries them: `Segmentation`, `FBank`, `Embedding`, `PldaRho` and `plda-parameters.json` of [speaker-diarization-coreml](https://huggingface.co/FluidInference/speaker-diarization-coreml). They are modified Core ML conversions by Fluid Inference of [pyannote/speaker-diarization-community-1](https://huggingface.co/pyannote/speaker-diarization-community-1) by pyannote, whose embedding model comes from [WeSpeaker](https://github.com/wenet-e2e/wespeaker) and whose PLDA parameters come from BUT Speech@FIT (Brno University of Technology), under [CC-BY-4.0](https://creativecommons.org/licenses/by/4.0/). Their notice is in the app as `SpeechModel/voices/NOTICE.md`. `ShowMyMeet/Speakers/VoiceTraits.swift` compares voices with the formulas of [VBx](https://github.com/BUTSpeechFIT/VBx) by BUT Speech@FIT; the code was written for this app.

## Qwen3

The language models the app can download, Qwen3 14B and 4B by the Qwen team, are not part of it. They come from the team's own pages on [huggingface.co](https://huggingface.co/Qwen) under the [Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0).

## llama.cpp

The app links [llama.cpp](https://github.com/ggml-org/llama.cpp) 1.2.0 by the ggml authors, under the [MIT License](ShowMyMeet/Language/llama.cpp-MIT.txt), which the app carries as `llama.cpp-MIT.txt`. Its source is not part of this repository: `scripts/build_engine.py` downloads and compiles it, and changes three lines so that it never starts a debugger or loads a library from a file.
