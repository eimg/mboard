"""Regenerate signed conversion plans when publishing new mixed voice packs.

Run on Apple silicon with ONNX Runtime 1.24.2. Keep graph structure and small
operator constants. Reconstruct the bulk tensors from the verified download.
"""
import hashlib
import json
import struct
import subprocess
import tempfile
import zipfile
import zlib
from pathlib import Path

import numpy as np
import onnx
from onnx import helper, numpy_helper as tensor
import onnxruntime as ort
from onnxruntime.tools.ort_format_model.ort_flatbuffers_py.fbs.InferenceSession import InferenceSession

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
CATALOG = ROOT / "android/app/src/main/assets/voices/catalog.json"


def optimize(model, output, library=None):
    options = ort.SessionOptions()
    options.intra_op_num_threads = 3
    options.log_severity_level = 3
    options.add_session_config_entry("session.disable_prepacking", "1")
    options.optimized_model_filepath = str(output)
    if library:
        options.register_custom_ops_library(str(library))
        options.graph_optimization_level = ort.GraphOptimizationLevel.ORT_DISABLE_ALL
    ort.InferenceSession(str(model), options, providers=["CPUExecutionProvider"])


def prune(graph):
    needed = {v.name for v in graph.output}
    for n in reversed(graph.node):
        if needed.intersection(n.output):
            needed.update(n.input)
    nodes = [n for n in graph.node if needed.intersection(n.output)]
    del graph.node[:]
    graph.node.extend(nodes)
    for field in (graph.input, graph.value_info, graph.initializer):
        used = [v for v in field if v.name in needed]
        del field[:]
        field.extend(used)


def project(weight, bias, styles):
    # Match the ordered single-precision multiply/add in the mobile converter.
    result = np.zeros((len(styles), len(bias)), np.float32)
    for j in range(128):
        result += styles[:, j, None] * weight[:, j]
    return result + bias


def transform(source, styles):
    model = onnx.load(source, load_external_data=False)
    g = model.graph
    binary = source.with_suffix(".bin").read_bytes()
    proto = source.read_bytes()
    offsets = {}
    for t in g.initializer:
        if t.external_data:
            fields = {x.key: x.value for x in t.external_data}
            offsets[t.name] = int(fields["offset"])
        elif t.raw_data:
            i = proto.index(t.raw_data)
            offsets[t.name] = len(binary) + i
    onnx.external_data_helper.load_external_data_for_model(model, str(source.parent))
    weights = {t.name: t for t in g.initializer}
    arrays = {k: tensor.to_array(t) for k, t in weights.items()}
    records = {k: [1, v] for k, v in offsets.items()}
    nodes = []
    table = 0
    for n in g.node:
        name = n.output[0]
        x = n.input[0] if n.input else None
        if n.op_type == "DequantizeLinear" and x in weights and weights[x].data_type == onnx.TensorProto.INT4:
            scale = n.input[1]
            assert arrays[x].shape[1] == 64
            arrays[name] = arrays[x].astype(np.float32) * arrays[scale][:, None]
            records[name] = [2, offsets[x], offsets[scale]]
        elif n.op_type == "Reshape" and all(k in arrays for k in n.input):
            arrays[name] = arrays[x].reshape(arrays[n.input[1]])
            g.initializer.append(tensor.from_array(arrays[name], name))
            if x in records:
                records[name] = records[x]
        elif n.op_type == "Gemm" and styles is not None:
            half = {"/Slice_output_0": 128, "/Slice_1_output_0": 0}[x]
            w, b = n.input[1:]
            assert records[w][0] == 2
            values = project(arrays[w], arrays[b], styles[:, half:half+128])
            key = f"style_table_{table}"
            table += 1
            records[key] = [4, *records[w][1:], offsets[b], half]
            g.initializer.append(tensor.from_array(values, key))
            nodes.append(helper.make_node("Gather", [key, "style_id"], [name], axis=0))
        else:
            nodes.append(n)
    if styles is not None:
        assert table == 70 and styles.shape in ((7, 256), (8, 256))
        g.input.append(helper.make_tensor_value_info("style_id", 7, [1]))
    del g.node[:]
    g.node.extend(nodes)
    prune(g)
    return model, records, binary + proto


def tile(model, records):
    g = model.graph
    model.opset_import.append(helper.make_opsetid("voice.lab", 1))
    w = {t.name: tensor.to_array(t) for t in g.initializer}
    count = 0
    for n in g.node:
        if n.op_type != "QLinearConv":
            continue
        x, xs, xz, key, ws, wz, ys, yz, *bias = n.input
        data = w[key]
        c, inputs, k = data.shape
        if c != inputs or c not in (128, 256):
            continue
        attrs = {a.name: helper.get_attribute_value(a) for a in n.attribute}
        d = attrs["dilations"][0]
        assert attrs["pads"] == [d*(k//2)]*2 and attrs["channels_last"] and attrs["strides"] == [1]
        assert not any(np.any(w[z]) for z in (xz, wz, yz)) and k in (3, 7, 11)
        packed = data.reshape(c//8, 8, c//4, 4, k).transpose(0, 4, 2, 1, 3).copy()
        weight, scale = f"packed_{count}", f"scale_{count}"
        records[weight] = [3, records[key][1], c, k]
        g.initializer.extend([tensor.from_array(packed, weight), tensor.from_array(w[xs]*w[ws]/w[ys], scale)])
        n.CopyFrom(helper.make_node("DotConv", [x, weight, scale, *bias], list(n.output),
                                    domain="voice.lab", name=f"Tile{count}", dilation=d))
        count += 1
    assert count == 48
    prune(g)


def recipe(output, records, source):
    data = bytearray(output.read_bytes())
    graph = InferenceSession.GetRootAsInferenceSession(data, 0).Model().Graph()
    base = np.frombuffer(data, np.uint8).ctypes.data
    spans = []
    for i in range(graph.InitializersLength()):
        t = graph.Initializers(i)
        name = t.Name().decode()
        n = t.RawDataLength()
        if n < 64 or name not in records:
            assert n <= 4096, (name, n)
            continue
        record = records[name]
        a = t.RawDataAsNumpy()
        if record[0] == 1 and source[record[1]:record[1]+n] != a.tobytes():
            assert n <= 4096
            continue
        spans.append((a.ctypes.data-base, n, record))
    result = bytearray()
    pos = 0
    for start, n, record in sorted(spans):
        assert start >= pos
        result.extend(struct.pack("<I", start-pos))
        result.extend(data[pos:start])
        result.extend(struct.pack("<II4I", n, *record, *([0]*(5-len(record)))))
        pos = start + n
    result.extend(struct.pack("<I", len(data)-pos))
    result.extend(data[pos:])
    result.extend(struct.pack("<I", 0))
    assert len(result) < 2_000_000
    return result, hashlib.sha256(data).hexdigest()


def build(pack, tmp, lib):
    voice = pack["id"]
    archive = ROOT / f"releases/voices-v1/nara-{voice}-mixed.zip"
    if hashlib.sha256(archive.read_bytes()).hexdigest() != pack["sha256"]:
        raise ValueError(voice)
    with zipfile.ZipFile(archive) as z:
        for part in pack["files"]:
            z.extract(part["name"], tmp)
    styles = np.array(json.loads((tmp/"voice.json").read_text())["styles"], np.float32)
    payload = bytearray()
    hashes = []
    for part in ("encoder", "decoder"):
        graph, records, source = transform(tmp/f"{part}.onnx", styles if part == "decoder" else None)
        path = tmp/"graph.onnx"
        onnx.save(graph, path)
        if part == "decoder":
            optimize(path, tmp/"fast.onnx")
            graph = onnx.load(tmp/"fast.onnx")
            tile(graph, records)
            onnx.save(graph, path)
        out = tmp/f"{part}.ort"
        optimize(path, out, lib if part == "decoder" else None)
        plan, digest = recipe(out, records, source)
        hashes.append(digest)
        payload.extend(plan)
    packed = zlib.compress(payload, 9)[2:-4]
    print(voice, len(packed), hashes, flush=True)
    (HERE/"plans"/f"{voice}.plan").write_bytes(packed)
    return hashes


if __name__ == "__main__":
    assert ort.__version__ == "1.24.2"
    with tempfile.TemporaryDirectory() as work:
        tmp = Path(work)
        lib = tmp/"dot.dylib"
        subprocess.run(["clang++", "-std=c++17", "-O3", "-mcpu=apple-m1", "-dynamiclib",
                        "-F", ROOT/"Dictation/Assets/Nara/ios-arm64",
                        "-I", ROOT/"Keyboard/Nara", HERE/"register.cpp", "-o", lib], check=True)
        manifest = {p["id"]: build(p, tmp, lib) for p in json.loads(CATALOG.read_text())}
        (HERE/"plans"/"manifest.json").write_text(json.dumps(manifest, indent=2)+"\n")
