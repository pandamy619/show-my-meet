#!/usr/bin/env python3
"""Builds the language engine, llama.cpp, into LanguageEngine/llama.xcframework as a static library.

    scripts/build_engine.py           build it if this version is not there yet
    scripts/build_engine.py --force   build it again

The app itself never downloads anything. The source is pinned by commit and SHA-256. Only the core is built: no
server, no downloads, no remote backends, no tools. PATCHES take out what is left of starting processes and loading
libraries, and FORBIDDEN proves that nothing of the kind, and no networking, is in the result.
"""

import concurrent.futures
import hashlib
import os
import re
import shutil
import subprocess
import sys
import tarfile
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WORK = os.path.join(ROOT, "build", "llama")
FOLDER = os.path.join(ROOT, "LanguageEngine")
FRAMEWORK = os.path.join(FOLDER, "llama.xcframework")

VERSION = "1.2.0"
COMMIT = "7b923e60af99239b876f33c192b736623ab573cf"
SHA256 = "f9de435f3b356d0be32198a3db551c100dcf2f6a4c85afb9c0f69a986a422fc0"
URL = "https://github.com/ggml-org/llama.cpp/archive/%s.tar.gz" % COMMIT
MINIMUM_SYSTEM = "15.0"
# The oldest processor of each kind that runs that system.
PROCESSORS = {"arm64": "-mcpu=apple-m1", "x86_64": "-march=x86-64-v3"}

# (file, text that must be there exactly once, what it becomes)
PATCHES = [
    # Never start a debugger when the engine fails. The compiler then drops the code that would.
    ("ggml/src/ggml.c", 'const char * GGML_BACKTRACE_LLDB = getenv("GGML_BACKTRACE_LLDB");',
     "const char * const GGML_BACKTRACE_LLDB = NULL;"),
    # Never load a backend from a file.
    ("ggml/src/ggml-backend-dl.cpp",
     "dl_handle * handle = dlopen(path.string().c_str(), RTLD_NOW | RTLD_LOCAL);\n    return handle;",
     "(void) path;\n    return nullptr;"),
    ("ggml/src/ggml-backend-dl.cpp", "return dlsym(handle, name);",
     "(void) handle;\n    (void) name;\n    return nullptr;"),
]
OPTIONS = {
    "CMAKE_BUILD_TYPE": "Release",
    "CMAKE_OSX_DEPLOYMENT_TARGET": MINIMUM_SYSTEM,
    "BUILD_SHARED_LIBS": "OFF",
    "LLAMA_BUILD_IS_DEV": "OFF",
    "LLAMA_BUILD_COMMON": "OFF",
    "LLAMA_BUILD_TESTS": "OFF",
    "LLAMA_BUILD_TOOLS": "OFF",
    "LLAMA_BUILD_EXAMPLES": "OFF",
    "LLAMA_BUILD_SERVER": "OFF",
    "LLAMA_BUILD_APP": "OFF",
    "LLAMA_BUILD_UI": "OFF",
    "LLAMA_USE_PREBUILT_UI": "OFF",
    "LLAMA_CONNECT": "OFF",
    "LLAMA_OPENSSL": "OFF",
    "LLAMA_SUBPROCESS": "OFF",
    "GGML_NATIVE": "OFF",
    "GGML_CCACHE": "OFF",
    "GGML_OPENMP": "OFF",
    "GGML_RPC": "OFF",
    "GGML_BACKEND_DL": "OFF",
    "GGML_BLAS": "OFF",
    "GGML_ACCELERATE": "ON",
    "GGML_METAL": "ON",
    "GGML_METAL_EMBED_LIBRARY": "ON",
}
HEADERS = ["include/llama.h"] + ["ggml/include/" + name for name in (
    "ggml.h", "ggml-alloc.h", "ggml-backend.h", "ggml-cpu.h", "ggml-opt.h", "gguf.h")]
MODULE_MAP = """module llama {
    header "llama.h"
    link "c++"
    link framework "Accelerate"
    link framework "Foundation"
    link framework "Metal"
    export *
}
"""
FORBIDDEN = re.compile(
    r"^_(socket|connect|bind|listen|accept|getaddrinfo|gethostbyname|sendto|recvfrom|CFSocket\w*|CFStream\w*"
    r"|nw_\w+|OBJC_CLASS_\$_NSURL(Session|Connection)\w*|fork|vfork|exec[lv]\w*|posix_spawn\w*|system|popen"
    r"|dlopen|dlsym)(\$\w+)?$")


def run(*command):
    result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    if result.returncode != 0:
        sys.exit("error: %s\n%s" % (" ".join(command), result.stdout.decode(errors="replace")[-6000:]))
    return result.stdout.decode(errors="replace")


def digest(path):
    value = hashlib.sha256()
    with open(path, "rb") as handle:
        while block := handle.read(1 << 20):
            value.update(block)
    return value.hexdigest()


def source():
    """The pinned source with PATCHES, unpacked anew."""
    archive = os.path.join(WORK, "src.tar.gz")
    os.makedirs(WORK, exist_ok=True)
    if not os.path.isfile(archive) or digest(archive) != SHA256:
        print("llama.cpp %s, 41 MB" % VERSION, flush=True)
        request = urllib.request.Request(URL, headers={"User-Agent": "show-my-meet-engine"})
        with urllib.request.urlopen(request, timeout=60) as response, open(archive, "wb") as handle:
            shutil.copyfileobj(response, handle)
        if digest(archive) != SHA256:
            sys.exit("error: the source of llama.cpp does not match its checksum")
    folder = os.path.join(WORK, "src")
    shutil.rmtree(folder, ignore_errors=True)
    with tarfile.open(archive) as tar:
        tar.extractall(WORK, filter="data")
    os.rename(os.path.join(WORK, "llama.cpp-" + COMMIT), folder)
    for name, old, new in PATCHES:
        path = os.path.join(folder, name)
        with open(path, encoding="utf-8") as handle:
            text = handle.read()
        if text.count(old) != 1:
            sys.exit("error: %s is not as expected, review PATCHES" % name)
        with open(path, "w", encoding="utf-8") as handle:
            handle.write(text.replace(old, new))
    return folder


def build(folder, processor):
    """One static library for one processor."""
    out = os.path.join(WORK, processor)
    shutil.rmtree(out, ignore_errors=True)
    # Paths of this Mac stay out of the library.
    flags = "%s -ffile-prefix-map=%s=llama.cpp" % (PROCESSORS[processor], folder)
    options = dict(OPTIONS, CMAKE_OSX_ARCHITECTURES=processor, CMAKE_SYSTEM_PROCESSOR=processor,
                   CMAKE_SYSTEM_NAME="Darwin", CMAKE_C_FLAGS=flags, CMAKE_CXX_FLAGS=flags, CMAKE_OBJC_FLAGS=flags)
    run("cmake", "-S", folder, "-B", out, *["-D%s=%s" % item for item in sorted(options.items())])
    jobs = max(2, ((os.cpu_count() or 4) - 2) // len(PROCESSORS))
    run("nice", "cmake", "--build", out, "--parallel", str(jobs))
    parts = sorted(os.path.join(directory, name) for directory, _, names in os.walk(out) for name in names
                   if name.endswith(".a"))
    library = os.path.join(out, "libllama-engine.a")
    run("libtool", "-static", "-D", "-no_warning_for_no_symbols", "-o", library, *parts)
    run("strip", "-S", library)
    return library


def check(library):
    found = sorted({symbol for symbol in run("nm", "-u", library).split() if FORBIDDEN.match(symbol)})
    if found:
        sys.exit("error: the engine references %s" % ", ".join(found))


def main():
    stamp = os.path.join(FRAMEWORK, "version.txt")
    with open(os.path.abspath(__file__), "rb") as handle:
        version = "%s %s %s\n" % (VERSION, COMMIT, hashlib.sha256(handle.read()).hexdigest())
    if os.path.isfile(stamp) and "--force" not in sys.argv[1:]:
        with open(stamp, encoding="utf-8") as handle:
            if handle.read() == version:
                print("the engine is complete")
                return
    folder = source()
    with concurrent.futures.ThreadPoolExecutor() as pool:
        libraries = list(pool.map(lambda processor: build(folder, processor), PROCESSORS))
    universal = os.path.join(WORK, "libllama-engine.a")
    run("lipo", "-create", *libraries, "-output", universal)
    check(universal)
    headers = os.path.join(WORK, "headers")
    shutil.rmtree(headers, ignore_errors=True)
    os.makedirs(headers)
    for name in HEADERS:
        shutil.copy(os.path.join(folder, name), headers)
    with open(os.path.join(headers, "module.modulemap"), "w", encoding="utf-8") as handle:
        handle.write(MODULE_MAP)
    shutil.rmtree(FRAMEWORK, ignore_errors=True)
    run("xcodebuild", "-create-xcframework", "-library", universal, "-headers", headers, "-output", FRAMEWORK)
    with open(stamp, "w", encoding="utf-8") as handle:
        handle.write(version)
    print("the engine is complete, %.1f MB" % (os.path.getsize(universal) / 1e6))


if __name__ == "__main__":
    main()
