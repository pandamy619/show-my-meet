#!/usr/bin/env python3
"""Converts GigaAM v4 to Core ML into SpeechModel/speech/. Run by `make speech-model`, which installs what it needs.

There is no ready Core ML version of this model. The script downloads the authors' weights, checks them against pinned
SHA-256 sums, and rewrites the streaming encoder with a fixed step: 0.64 s of sound go in, and what the model remembers
goes in and out as plain arrays. It then compares every step with the authors' own code and only saves a model that
agrees.
"""

import hashlib
import json
import os
import shutil
import subprocess
import sys
import urllib.request
import warnings

import numpy as np
import torch
import torch.nn.functional as F

import coremltools as ct
import coremltools.optimize.coreml as cto
import gigaam
from gigaam.encoder import RoPETable, apply_rope
from sentencepiece import SentencePieceProcessor

warnings.filterwarnings("ignore")

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WORK = os.path.join(ROOT, "build", "convert")
TARGET = os.path.join(ROOT, "SpeechModel", "speech")
SOURCE = "https://cdn.chatwm.opensmodel.sberdevices.ru/GigaAM/"
WEIGHTS = {
    "v4_rnnt.ckpt": "3b44d3f09af3619e5a36efa86debc2807158e077457d41f683b9155ca7bd5f19",
    "v4_rnnt_e2e_tokenizer.model": "f547bcb38e071694ef1ddb25d9d40c86b4ab88cd0b16ab9fd52f27dd52c48e39",
    "v4_rnnt_raw_tokenizer.model": "dcbe2598d1b374065091832970593a06065d498a43fbb1787de73e180d0556bc",
}
STEP_MS = 640


def download():
    """The weights are a pickle, so nothing may read them before their sum is checked."""
    folder = os.path.join(WORK, "weights")
    os.makedirs(folder, exist_ok=True)
    for name, digest in WEIGHTS.items():
        path = os.path.join(folder, name)
        if not os.path.exists(path):
            print("downloading", name, flush=True)
            urllib.request.urlretrieve(SOURCE + name, path)
        with open(path, "rb") as handle:
            if hashlib.file_digest(handle, "sha256").hexdigest() != digest:
                sys.exit("error: %s does not match its checksum" % name)
    return folder


def convolve(x, layer, first):
    return F.conv2d(x, layer.weight, layer.bias, stride=layer.stride, padding=(0, int(first)))


class Encoder(torch.nn.Module):
    """One step of the streaming encoder and the part of the joint network that depends on it alone."""

    def __init__(self, stream):
        super().__init__()
        self.encoder = stream.model.encoder
        self.project = stream.model.heads["e2e"].joint.enc
        self.past = stream._left_context
        self.step = stream._chunk_size
        self.ropes, self.masks = [], []
        encoder = self.encoder
        for factor, width in zip(encoder.downsampling_factor, encoder.qdims):
            table = encoder.encoder.rope_bank.tables[RoPETable.key(width, encoder.max_seq_len)]
            cos, sin = table(torch.arange((self.past + self.step) // factor))
            self.ropes.append((cos.clone(), sin.clone()))
            # Where a step begins does not matter as long as it is a multiple of its length.
            start = 100 * self.step
            queries = start + torch.arange(self.step // factor)[:, None] * factor
            keys = start - self.past + torch.arange((self.past + self.step) // factor)[None] * factor
            window = encoder._context_window(self.step, self.past)
            self.masks.append(encoder._attention_mask(queries, keys, self.step, window, self.past).float()[None])

    def empty_memory(self):
        front = self.encoder.encoder_embed
        x = torch.zeros(1, 1, self.step * 4, self.encoder.feat_in)
        memory = []
        for index, layer in enumerate((front.conv1, front.conv2, front.conv3)):
            memory.append(x.new_zeros(1, x.shape[1], 2 if index == 0 else 1, x.shape[3]))
            x = convolve(torch.cat((memory[-1], x), 2), layer, index == 0)
        memory.append(x.new_zeros(1, x.shape[1], 2, x.shape[3]))
        for factor, stack in zip(self.encoder.downsampling_factor, self.encoder.encoder.encoders):
            count, past = len(stack.layers), self.past // factor
            width = stack.layers[0].feed_forward1.in_proj.in_features
            memory += [torch.zeros(count, past, width), torch.zeros(count, past, width)]
            module = stack.layers[0].conv_module
            if module is not None:
                radius = module.depthwise_conv.kernel_size[0] // 2
                memory += [torch.zeros(count, past, width), torch.zeros(count, width, radius)]
        return memory

    def forward(self, mel, known, *memory):
        x, new = self.front(mel, memory[:4])
        memory = list(memory[4:])
        for factor, stack, rope, mask in zip(
            self.encoder.downsampling_factor, self.encoder.encoder.encoders, self.ropes, self.masks
        ):
            size = self.step // factor
            allowed = mask * torch.cat((known[:, ::factor], torch.ones(1, size)), 1)[:, None]
            x, remembered = self.stack(stack, x.reshape(1, size, -1), allowed, rope, memory)
            x = x.reshape(1, self.step, -1)
            new += remembered
        return (self.project(self.encoder.encoder.out_norm(x)), *new)

    def front(self, mel, memory):
        front, new = self.encoder.encoder_embed, []
        x = mel.transpose(1, 2).unsqueeze(1)
        for index, layer in enumerate((front.conv1, front.conv2, front.conv3)):
            joined = torch.cat((memory[index], x), 2)
            new.append(joined[:, :, -(2 if index == 0 else 1):])
            x = front.activation(convolve(joined, layer, index == 0))
        joined, block = torch.cat((memory[3], x), 2), front.convnext
        new.append(joined[:, :, -2:])
        y = F.conv2d(joined, block.depthwise_conv.weight, block.depthwise_conv.bias, padding=(0, 1),
                     groups=joined.shape[1])
        x = x + block.pointwise_conv2(block.activation(block.pointwise_conv1(y)))
        return front.out(x.transpose(1, 2).flatten(2)), new

    def stack(self, stack, original, allowed, rope, memory):
        has_convolution = stack.layers[0].conv_module is not None
        remembered = [memory.pop(0) for _ in range(4 if has_convolution else 2)]
        new = [[] for _ in remembered]
        x = stack.proj(original)
        bypass = stack.residual_scales[0] * x
        x = stack.input_scale * x
        for index, layer in enumerate(stack.layers):
            x, states = self.layer(layer, x, allowed, rope, [value[index:index + 1] for value in remembered])
            for values, state in zip(new, states):
                values.append(state)
            bypass = bypass + stack.residual_scales[index + 1] * x
        return original + stack.proj(bypass, transpose=True), [torch.cat(values) for values in new]

    def layer(self, layer, x, allowed, rope, memory):
        original, past = x, memory[0].shape[1]
        queries = torch.cat((memory[0], x), 1)
        x = x + layer.feed_forward1(x)
        values = torch.cat((memory[1], x), 1)
        states = [queries[:, -past:], values[:, -past:]]
        x = x + self.attention(layer.self_attn, queries, values, allowed, rope, past)
        if layer.conv_module is not None:
            change, more = self.convolution(layer.conv_module, x, allowed, memory[2], memory[3])
            x, states = x + change, states + more
        if layer.feed_forward2 is not None:
            x = x + layer.feed_forward2(x)
        return layer.norm(original + 0.25 * (x - original)), states

    def attention(self, module, queries, values, allowed, rope, past):
        size, heads = queries.shape[1], module.heads
        query, key = [
            apply_rope(value.reshape(1, size, heads, module.qdim).transpose(1, 2), *rope)
            for value in module.qk_in_proj(module.in_norm(queries)).chunk(2, -1)
        ]
        value, gate_in, gate_out = module.vg_in_proj(values).chunk(3, -1)
        value = (value * gate_in.sigmoid()).reshape(1, size, heads, module.vdim).transpose(1, 2)
        scores = (query[:, :, past:] * module.qdim ** -0.5) @ key.transpose(-1, -2)
        weights = (scores + (allowed[:, None] - 1) * 1e4).softmax(-1)
        heard = (weights @ value).transpose(1, 2).reshape(1, size - past, heads * module.vdim)
        return module.out_proj(heard * gate_out[:, past:].sigmoid())

    def convolution(self, module, x, allowed, history, before):
        x, gate = module.in_proj(x).chunk(2, -1)
        joined = torch.cat((history, x), 1)
        mean = (allowed / allowed.sum(-1, keepdim=True)) @ joined * module.weighted_mean.weights
        radius = before.shape[2]
        # A step never sees the next one, so there is silence to its right.
        sound = torch.cat((before, x.transpose(1, 2)), 2)
        layer = module.depthwise_conv
        y = F.conv1d(F.pad(sound, (0, radius)), layer.weight, layer.bias, groups=sound.shape[1])
        change = module.out_proj((y.transpose(1, 2) + mean) * gate.sigmoid())
        return change, [joined[:, -history.shape[1]:], sound[:, :, -radius:]]


class Predictor(torch.nn.Module):
    def __init__(self, head):
        super().__init__()
        self.head = head

    def forward(self, token, hidden, cell):
        found, (hidden, cell) = self.head.decoder.lstm(
            self.head.decoder.embed(token).transpose(0, 1), (hidden, cell))
        return self.head.joint.pred(found.transpose(0, 1)), hidden, cell


class Joint(torch.nn.Module):
    def __init__(self, head):
        super().__init__()
        self.head = head

    def forward(self, encoded, predicted):
        return self.head.joint.joint_net(encoded + predicted).argmax(-1).to(torch.int32)


def check(stream, encoder):
    """Runs noise that rises and falls through both and compares the outputs, also while the past is not known yet."""
    sound = torch.randn(1, 16000 * 8, generator=torch.Generator().manual_seed(1))
    sound = sound * torch.sin(torch.arange(sound.shape[1]) / 9000).abs() * 0.1
    mel, _ = stream.model.preprocessor(sound, torch.tensor([sound.shape[1]]))
    state = stream.model.encoder.create_stream_state(encoder.step, encoder.past)
    memory, size, worst = encoder.empty_memory(), encoder.step * 4, 0.0
    for step in range(mel.shape[-1] // size):
        part = mel[..., step * size:(step + 1) * size]
        theirs, _, state = stream.model.encoder(part, torch.tensor([size]), state=state)
        known = (torch.arange(encoder.past)[None] >= encoder.past - min(encoder.past, step * encoder.step)).float()
        ours, *memory = encoder(part, known, *memory)
        worst = max(worst, (encoder.project(theirs.transpose(1, 2)) - ours).abs().max().item())
    print("largest difference from the authors' encoder: %.4f" % worst)
    if worst > 0.02:
        sys.exit("error: the rewritten encoder does not agree with the authors'")


def convert(module, inputs, outputs, units, precision):
    arrays = {name: value.numpy() for name, value in inputs.items()}
    return ct.convert(
        torch.jit.trace(module.eval(), tuple(inputs.values()), check_trace=False),
        inputs=[ct.TensorType(name=name, shape=value.shape, dtype=value.dtype) for name, value in arrays.items()],
        outputs=[ct.TensorType(name=name, dtype=kind) for name, kind in outputs.items()],
        compute_units=units, compute_precision=precision, minimum_deployment_target=ct.target.macOS15,
        convert_to="mlprogram")


def save(model, name):
    package = os.path.join(WORK, name + ".mlpackage")
    shutil.rmtree(package, ignore_errors=True)
    model.save(package)
    shutil.rmtree(os.path.join(TARGET, name + ".mlmodelc"), ignore_errors=True)
    subprocess.run(["xcrun", "coremlcompiler", "compile", package, TARGET, "--platform", "macOS",
                    "--deployment-target", "15.0"], check=True, stdout=subprocess.DEVNULL)


@torch.inference_mode()
def main():
    folder = download()
    os.makedirs(TARGET, exist_ok=True)
    stream = gigaam.load_model("v4_rnnt", fp16_encoder=False, device="cpu", download_root=folder,
                               streaming=True, future_context_ms=STEP_MS)
    encoder, head = Encoder(stream).eval(), stream.model.heads["e2e"]
    check(stream, encoder)

    memory = encoder.empty_memory()
    inputs = {"mel": torch.zeros(1, encoder.encoder.feat_in, encoder.step * 4), "known": torch.ones(1, encoder.past)}
    inputs.update({"memory_%d" % index: value for index, value in enumerate(memory)})
    outputs = {"encoded": np.float32}
    outputs.update({"new_memory_%d" % index: np.float32 for index in range(len(memory))})
    model = convert(encoder, inputs, outputs, ct.ComputeUnit.CPU_AND_NE, ct.precision.FLOAT16)
    eight_bits = cto.OpLinearQuantizerConfig(mode="linear_symmetric", weight_threshold=2048)
    save(cto.linear_quantize_weights(model, config=cto.OptimizationConfig(global_config=eight_bits)), "Encoder")

    state = torch.zeros(1, 1, head.decoder.pred_hidden)
    save(convert(Predictor(head), {"token": torch.zeros(1, 1, dtype=torch.int32), "hidden": state, "cell": state},
                 {"predicted": np.float32, "new_hidden": np.float32, "new_cell": np.float32},
                 ct.ComputeUnit.CPU_ONLY, ct.precision.FLOAT32), "Predictor")
    width = head.joint.enc.out_features
    save(convert(Joint(head), {"encoded": torch.zeros(1, encoder.step, width), "predicted": torch.zeros(1, 1, width)},
                 {"tokens": np.int32}, ct.ComputeUnit.CPU_ONLY, ct.precision.FLOAT32), "Joint")

    pieces = SentencePieceProcessor()
    pieces.load(os.path.join(folder, "v4_rnnt_e2e_tokenizer.model"))
    with open(os.path.join(TARGET, "vocabulary.json"), "w", encoding="utf-8") as handle:
        json.dump([pieces.IdToPiece(index) for index in range(len(pieces))], handle, ensure_ascii=False)
    shutil.copy(os.path.join(ROOT, "LICENSES", "GigaAM-MIT.txt"), os.path.join(TARGET, "LICENSE.txt"))
    print("the speech model is in", os.path.relpath(TARGET, ROOT))


if __name__ == "__main__":
    main()
