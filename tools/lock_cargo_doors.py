"""Keep KC-390 ramp, side doors and deflectors in their closed pose at every argument value.

Only key values of arguments 900-904 are replaced; damage visibility and the
TAIL_BOTTOM cargo-door fragment are unchanged. Apply after remap_door_args.py.
"""
import argparse
import contextlib
import io
import struct
from pathlib import Path

from orient_drogue_connector import load_parser

ARGUMENTS = {900, 901, 902, 903, 904}
MODELS = ("KC-390.edm", "KC-390_lod01.edm", "KC-390_lod02.edm", "KC-390_lod03.edm", "KC-390_collision.edm")


def encode(keys, rotation, closed=None):
    data = bytearray()
    for key in keys:
        value = closed if closed is not None else key.value
        if rotation:
            value = (value[1], value[2], value[3], value[0])
        data.extend(struct.pack("<d" + str(len(value)) + "d", key.frame, *value))
    return bytes(data)


def patch(data, name, parser_class):
    parser = parser_class(io.BytesIO(data))
    messages = io.StringIO()
    with contextlib.redirect_stdout(messages):
        model = parser.parse()
    if messages.getvalue() or parser.r.remaining():
        raise ValueError(f"Incomplete EDM parse: {name}")
    patches, found = [], set()
    for node in model.nodes:
        for field in ("pos_data", "rot_data"):
            for argument, keys in getattr(node, field, []):
                if argument not in ARGUMENTS:
                    continue
                found.add(argument)
                zero = [key.value for key in keys if key.frame == 0]
                if not zero and len(keys) == 1:
                    zero = [keys[0].value]
                if len(zero) != 1:
                    raise ValueError(f"Missing closed key: {name}/{node.name}")
                original = struct.pack("<II", argument, len(keys)) + encode(keys, field == "rot_data")
                replacement = struct.pack("<II", argument, len(keys)) + encode(keys, field == "rot_data", zero[0])
                start, end = parser.records[id(node)]
                offset = data.find(original, start, end)
                if offset < 0 or data.find(original, offset + 1, end) >= 0:
                    raise ValueError(f"Ambiguous key record: {name}/{node.name}")
                if original != replacement:
                    patches.append((offset, offset + len(original), replacement))
        for argument, _ in getattr(node, "scale_data", []):
            if argument in ARGUMENTS:
                raise ValueError(f"Unexpected door scale animation: {name}/{node.name}")
    if not {900, 901, 902} <= found:
        raise ValueError(f"Missing door/ramp arguments: {name}")
    root_end = parser.records[id(model.root)][1]
    declared = struct.unpack_from("<I", data, root_end - 4)[0]
    if declared < 905:
        patches.append((root_end - 4, root_end, struct.pack("<I", 905)))
    output = bytearray(data)
    for start, end, replacement in patches:
        output[start:end] = replacement
    return bytes(output), len(patches)


def main():
    options = argparse.ArgumentParser()
    options.add_argument("--importer", required=True, type=Path)
    options.add_argument("--apply", action="store_true")
    options.add_argument("--shapes", type=Path, default=Path(__file__).resolve().parent.parent / "Shapes")
    options = options.parse_args()
    parser_class, _ = load_parser(options.importer)
    results = []
    for name in MODELS:
        path = options.shapes / name
        data, changed = patch(path.read_bytes(), name, parser_class)
        again, remaining = patch(data, name, parser_class)
        if again != data or remaining:
            raise ValueError(f"Patch is not stable: {name}")
        print(f"{name}: {changed} door/ramp tracks {'locked' if options.apply else 'to lock'}")
        results.append((path, data, changed))
    if options.apply:
        for path, data, changed in results:
            if changed:
                path.write_bytes(data)


if __name__ == "__main__":
    main()
