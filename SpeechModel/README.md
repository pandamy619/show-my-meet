# Speech and voice models

The app carries this folder and reads its models from it. The files, about 255 MB, are not in the repository. Get them with:

```bash
make speech-model model
```

`make speech-model` makes `speech/`. It downloads the weights of [GigaAM v4](https://github.com/salute-developers/GigaAM) by Salute Developers and converts them to Core ML with [scripts/convert_speech_model.py](../scripts/convert_speech_model.py); there is no ready Core ML version. That needs Python 3.12 and about 1.3 GB of downloads in `build/convert`, which can be deleted afterwards. The model is under the MIT License (`speech/LICENSE.txt`).

`make model` downloads `voices/`, a pinned version of [speaker-diarization-coreml](https://huggingface.co/FluidInference/speaker-diarization-coreml), and checks both models against [scripts/speech_model.json](../scripts/speech_model.json). These are pyannote's Community-1, under CC-BY-4.0 (`voices/NOTICE.md`, downloaded with them).

Without the models the app builds and records, but does not transcribe or tell speakers apart.
