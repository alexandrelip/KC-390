"""Aligns the KC-390 drogue connectors (Drogue1 / Drogue2) with the native KC-130 ones.

The simulator reads the drogue connector's transform from the model. In the KC-130 the connector axes are: local x towards the tail, y up, z to the left (unit scale). The
KC-390 connectors came out of the FSX conversion with x pointing sideways and a 0.763 scale inherited from the hose chain, which is the one difference that stays after the hose
geometry (connector position at full extension = the refueling_points of Entry/KC-390.lua) has been matched. Only the matrix of the two leaf "Connector Transform" nodes
changes (nothing else is attached to them); the position of the connector is untouched.

Usage: python orient_drogue_connector.py --importer <dcs_edm_importer folder> [--apply]
"""
import argparse
import contextlib
import io
import struct
import sys
import types
from pathlib import Path

import numpy as np

MODELS = ("KC-390.edm", "KC-390_lod01.edm", "KC-390_lod02.edm", "KC-390_lod03.edm")
EXTENSION = {"Drogue1": 42, "Drogue2": 71}
TARGET = np.array([[-1.0, 0, 0], [0, 1.0, 0], [0, 0, -1.0]]).T  # columns: local x, y, z in the aircraft frame


def load_parser(importer):
    package = types.ModuleType("dcs_edm_importer")
    package.__path__ = [str(importer)]
    sys.modules["dcs_edm_importer"] = package
    from dcs_edm_importer.edm.parser import EDMFileParser
    from dcs_edm_importer.edm import types as edm_types

    class Recording(EDMFileParser):
        def __init__(self, stream):
            super().__init__(stream)
            self.records = {}

        def _read_named_type(self):
            start = self.r.tell()
            result = super()._read_named_type()
            self.records[id(result)] = (start, self.r.tell())
            return result

    return Recording, edm_types


def matrix(values):
    return np.array(values, dtype=float).reshape(4, 4).T


def quaternion(q):
    w, x, y, z = q
    norm = (w * w + x * x + y * y + z * z) ** 0.5
    w, x, y, z = w / norm, x / norm, y / norm, z / norm
    result = np.eye(4)
    result[:3, :3] = [[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
                      [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
                      [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]]
    return result


def sample(keys, value, rotation=False):
    keys = sorted(keys, key=lambda key: key.frame)
    if value <= keys[0].frame:
        return np.array(keys[0].value, dtype=float)
    if value >= keys[-1].frame:
        return np.array(keys[-1].value, dtype=float)
    for first, second in zip(keys, keys[1:]):
        if first.frame <= value <= second.frame:
            factor = (value - first.frame) / (second.frame - first.frame)
            a, b = np.array(first.value, dtype=float), np.array(second.value, dtype=float)
            if rotation and a @ b < 0:
                b = -b
            result = a + factor * (b - a)
            return result / np.linalg.norm(result) if rotation else result


def local(node, edm_types, arguments):
    if isinstance(node, edm_types.TransformNode):
        return matrix(node.matrix)
    if isinstance(node, edm_types.ArgAnimationNode):
        base = node.base
        position = np.array(base.position, dtype=float)
        for argument, keys in node.pos_data:
            position = position + sample(keys, arguments.get(argument, 0.0))
        rotation = np.eye(4)
        for argument, keys in node.rot_data:
            rotation = rotation @ quaternion(sample(keys, arguments.get(argument, 0.0), True))
        translate = np.eye(4)
        translate[:3, 3] = position
        scale = np.diag([*(base.scale or (1, 1, 1)), 1.0])
        return matrix(base.matrix) @ translate @ quaternion(base.quat1) @ rotation @ scale @ quaternion(base.quat2)
    return np.eye(4)


def world(index, nodes, edm_types, arguments):
    chain = []
    while 0 <= index < len(nodes):
        chain.append(index)
        index = nodes[index].parent_idx
    result = np.eye(4)
    for item in reversed(chain):
        result = result @ local(nodes[item], edm_types, arguments)
    return result


def patch(data, name, parser_class, edm_types):
    parser = parser_class(io.BytesIO(data))
    messages = io.StringIO()
    with contextlib.redirect_stdout(messages):
        model = parser.parse()
    if messages.getvalue() or parser.r.remaining():
        raise ValueError(f"Incomplete EDM parse: {name}")
    patches = []
    for connector in model.connectors:
        extension = EXTENSION.get(connector.name)
        if extension is None:
            continue
        node = model.nodes[connector.parent]
        if node.name != "Connector Transform" or any(other.parent_idx == connector.parent for other in model.nodes):
            raise ValueError(f"Unexpected connector parent in {name}")
        parent_world = world(node.parent_idx, model.nodes, edm_types, {extension: 1.0})
        current = parent_world @ matrix(node.matrix)
        wanted_rotation = np.linalg.inv(parent_world[:3, :3]) @ TARGET
        # a pure rotation: the connector keeps the uniform scale it inherits from the hose chain, only its axes change
        wanted_rotation = wanted_rotation / np.linalg.norm(wanted_rotation, axis=0)
        new = matrix(node.matrix).copy()
        new[:3, :3] = wanted_rotation
        check = parent_world @ new
        scale = np.linalg.norm(parent_world[:3, 0])
        if not np.allclose(check[:3, 3], current[:3, 3], atol=1e-6) or not np.allclose(check[:3, :3], TARGET * scale, atol=1e-6):
            raise ValueError(f"Connector matrix check failed in {name}")
        start, end = parser.records[id(node)]
        flat = new.T.reshape(16)
        patches.append((end - 128, end, struct.pack("<16d", *flat)))
    output = bytearray(data)
    changed = 0
    for start, end, replacement in sorted(patches, reverse=True):
        if bytes(output[start:end]) != replacement:
            changed += 1
        output[start:end] = replacement
    return bytes(output), changed


def main():
    options = argparse.ArgumentParser()
    options.add_argument("--importer", type=Path, required=True)
    options.add_argument("--apply", action="store_true")
    options.add_argument("--shapes", type=Path, default=Path(__file__).resolve().parent.parent / "Shapes")
    options = options.parse_args()
    parser_class, edm_types = load_parser(options.importer)
    results = []
    for name in MODELS:
        path = options.shapes / name
        data, changed = patch(path.read_bytes(), name, parser_class, edm_types)
        again, remaining = patch(data, name, parser_class, edm_types)
        if remaining or again != data:
            raise ValueError(f"Patch is not stable: {name}")
        print(f"{name}: {changed} connector matrix(es) {'updated' if options.apply else 'to update'}")
        results.append((path, data, changed))
    if options.apply:
        for path, data, changed in results:
            if changed:
                path.write_bytes(data)


if __name__ == "__main__":
    main()
