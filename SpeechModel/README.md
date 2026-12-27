# Speech and voice models

The app carries this folder and reads its models from it. The files, about 620 MB, are not in the repository. Get them with:

```bash
make model
```

It downloads the pinned versions of [nemotron-labs-unified-asr-0.6b-coreml](https://huggingface.co/FluidInference/nemotron-labs-unified-asr-0.6b-coreml) and [speaker-diarization-coreml](https://huggingface.co/FluidInference/speaker-diarization-coreml) and checks every file against [scripts/speech_model.json](../scripts/speech_model.json). Without them the app builds and records, but does not transcribe or tell speakers apart.

The speech model is NVIDIA's Nemotron Unified ASR 0.6B, under the OpenMDW License 1.1 (`LICENSE.md`, downloaded with it).

The models in `voices/` are pyannote's Community-1, under CC-BY-4.0 (`voices/NOTICE.md`, downloaded with them).
