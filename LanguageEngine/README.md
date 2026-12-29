# Language engine

The app links the library in this folder to run a language model. It is not in the repository. Build it with:

```bash
make engine
```

This downloads the source of [llama.cpp](https://github.com/ggml-org/llama.cpp) 1.2.0, 41 MB and pinned by its SHA-256, into `build/llama` and compiles it, which takes less than a minute on an M3 Max and needs [CMake](https://cmake.org). See [scripts/build_engine.py](../scripts/build_engine.py): only the core is built, without servers, downloads and remote backends, and what is left of starting processes and loading libraries is taken out.

The model is not part of the app. llama.cpp is under the [MIT License](../ShowMyMeet/Language/llama.cpp-MIT.txt).
