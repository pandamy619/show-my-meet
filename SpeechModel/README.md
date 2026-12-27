# Speech model

The app carries this folder and reads the speech model from it. The model files, about 600 MB, are not in the repository. Get them with:

```bash
make model
```

It downloads the pinned version of [nemotron-labs-unified-asr-0.6b-coreml](https://huggingface.co/FluidInference/nemotron-labs-unified-asr-0.6b-coreml) and checks every file against [scripts/speech_model.json](../scripts/speech_model.json). Without the model the app builds and records, but does not transcribe.

The model is NVIDIA's Nemotron Unified ASR 0.6B, under the OpenMDW License 1.1 (`LICENSE.md`, downloaded with it).
