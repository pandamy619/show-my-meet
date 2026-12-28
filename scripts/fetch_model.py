#!/usr/bin/env python3
"""Downloads the voice models into SpeechModel/ and checks them and the speech model, which `make speech-model` makes.

    scripts/fetch_model.py           download what is missing or wrong
    scripts/fetch_model.py --check   only check; fails if a model is not complete

The app itself never downloads anything. The versions, sizes and SHA-256 sums are pinned in speech_model.json.
"""

import hashlib
import json
import os
import sys
import urllib.request

SCRIPTS = os.path.dirname(os.path.abspath(__file__))
FOLDER = os.path.join(os.path.dirname(SCRIPTS), "SpeechModel")


def is_right(path, entry):
    if not os.path.isfile(path) or os.path.getsize(path) != entry["size"]:
        return False
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        while block := handle.read(1 << 20):
            digest.update(block)
    return digest.hexdigest() == entry["sha256"]


def download(url, path, entry):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    part = path + ".part"
    request = urllib.request.Request(url, headers={"User-Agent": "show-my-meet-model"})
    with urllib.request.urlopen(request, timeout=60) as response, open(part, "wb") as handle:
        while block := response.read(1 << 20):
            handle.write(block)
    if not is_right(part, entry):
        os.remove(part)
        sys.exit("error: %s does not match its checksum" % entry["file"])
    os.replace(part, path)


def main():
    with open(os.path.join(SCRIPTS, "speech_model.json"), encoding="utf-8") as handle:
        pinned = json.load(handle)
    models = pinned["models"]
    missing = [(model, entry) for model in models for entry in model["files"]
               if not is_right(os.path.join(FOLDER, entry["file"]), entry)]
    if missing and "--check" in sys.argv[1:]:
        sys.exit("error: the models are not complete, run `make model`")
    for model, entry in missing:
        print("%s, %.1f MB" % (entry["file"], entry["size"] / 1e6), flush=True)
        url = "https://huggingface.co/%s/resolve/%s/%s" % (model["repository"], model["revision"], entry["source"])
        download(url, os.path.join(FOLDER, entry["file"]), entry)
    if not all(is_right(os.path.join(FOLDER, entry["file"]), entry) for entry in pinned["converted"]):
        sys.exit("error: the speech model is not complete, run `make speech-model`")
    print("the models are complete")


if __name__ == "__main__":
    main()
