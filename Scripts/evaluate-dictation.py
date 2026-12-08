#!/usr/bin/env python3
"""Compare the bundled quantized recognizer with its source model on a local holdout.

Manifest: UTF-8 TSV, with a header containing `audio` and `text`. Audio paths are
relative to the manifest; WAV inputs must be 16 kHz mono PCM16 and 0.45–15 seconds.
All input, recognition and reporting stay local. Requires numpy and onnxruntime 1.24.2.
"""
import argparse
import csv
import json
from pathlib import Path
import statistics
import sys
import time
import wave

import numpy as np
import onnxruntime as ort


def distance(left, right):
    row = list(range(len(right) + 1))
    for i, a in enumerate(left, 1):
        next_row = [i]
        for j, b in enumerate(right, 1):
            next_row.append(min(next_row[-1] + 1, row[j] + 1, row[j - 1] + (a != b)))
        row = next_row
    return row[-1]


def session(model):
    options = ort.SessionOptions()
    options.intra_op_num_threads = 2
    options.graph_optimization_level = ort.GraphOptimizationLevel.ORT_DISABLE_ALL
    options.enable_cpu_mem_arena = False
    options.enable_mem_pattern = False
    options.add_session_config_entry("session.disable_prepacking", "1")
    return ort.InferenceSession(str(model), options, providers=["CPUExecutionProvider"])


def recognize(engine, audio, vocabulary):
    started = time.perf_counter()
    ids = engine.run(["ids"], {"audio": audio})[0].reshape(-1)
    elapsed = time.perf_counter() - started
    previous, tokens = -1, []
    for raw in ids:
        token = int(raw)
        if token != previous and token != 0:
            tokens.append("\ufffd" if token == 1 else vocabulary[token])
        previous = token
    return "".join(tokens), elapsed


def main():
    root = Path(__file__).resolve().parent.parent
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("--baseline", type=Path, required=True, help="Pinned source freococo.onnx")
    parser.add_argument("--model", type=Path, default=root / "Dictation/Assets/freococo.ort")
    parser.add_argument("--vocab", type=Path, default=root / "Dictation/vocab.json")
    parser.add_argument("--max-cer-regression", type=float, default=0.02,
                        help="Maximum permitted increase in aggregate character error rate (default: 0.02)")
    args = parser.parse_args()
    if ort.__version__ != "1.24.2":
        parser.error("Use onnxruntime==1.24.2 to match the bundled runtime.")
    if args.max_cer_regression < 0:
        parser.error("--max-cer-regression must be nonnegative")
    with args.vocab.open(encoding="utf-8") as source:
        vocabulary = {value: key for key, value in json.load(source).items()}
    engines = {"baseline": session(args.baseline), "quantized": session(args.model)}
    errors, durations = {name: 0 for name in engines}, {name: [] for name in engines}
    characters, examples = 0, []
    with args.manifest.open(encoding="utf-8", newline="") as source:
        manifest = csv.DictReader(source, delimiter="\t")
        if not {"audio", "text"}.issubset(manifest.fieldnames or []):
            parser.error("Manifest must have audio and text columns.")
        for item in manifest:
            reference = item["text"]
            audio_path = args.manifest.parent / item["audio"]
            with wave.open(str(audio_path)) as audio_file:
                if (audio_file.getnchannels(), audio_file.getsampwidth(), audio_file.getframerate(), audio_file.getcomptype()) != (1, 2, 16_000, "NONE"):
                    parser.error(f"{audio_path}: expected 16 kHz mono PCM16 WAV")
                seconds = audio_file.getnframes() / 16_000
                if not 0.45 <= seconds <= 15:
                    parser.error(f"{audio_path}: expected 0.45–15 seconds")
                audio = np.frombuffer(audio_file.readframes(audio_file.getnframes()), dtype="<i2").astype(np.float32).reshape(1, -1) / 32768
            characters += len(reference)
            example = {"audio": str(audio_path), "reference": reference, "seconds": seconds}
            for name, engine in engines.items():
                text, elapsed = recognize(engine, audio, vocabulary)
                edits = distance(reference, text)
                errors[name] += edits
                durations[name].append(elapsed)
                example[name] = {"text": text, "character_errors": edits, "seconds": elapsed}
            examples.append(example)
    if not examples or not characters:
        parser.error("Provide at least one example and a nonempty reference transcription.")
    rates = {name: errors[name] / characters for name in engines}
    regression = rates["quantized"] - rates["baseline"]
    passed = regression <= args.max_cer_regression + 1e-12
    print(json.dumps({"examples": examples, "reference_characters": characters,
                      "character_error_rate": rates, "cer_regression": regression,
                      "median_inference_seconds": {name: statistics.median(values) for name, values in durations.items()},
                      "model_bytes": args.model.stat().st_size, "passed": passed}, ensure_ascii=False, indent=2))
    return 0 if passed else 1


if __name__ == "__main__":
    sys.exit(main())
