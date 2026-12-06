"""Moves the KC-390 ramp, paratroop-door and air-deflector animations to draw arguments that DCS does not drive itself.

DCS writes its own values into the low arguments of every aircraft (argument 18 swings between -1 and 1 while taxiing and
argument 31 is fixed at 0.1), so a model that animates doors on them opens its doors on the ground and in flight.

Usage: python remap_door_args.py --importer <dcs_edm_importer folder> [--apply]
"""
import argparse
import contextlib
import io
import struct
import sys
import types
from pathlib import Path

REMAP = {18: 900, 19: 902, 20: 901, 30: 903, 31: 904}
MODELS = ("KC-390.edm", "KC-390_lod01.edm", "KC-390_lod02.edm", "KC-390_lod03.edm", "KC-390_collision.edm")


def load_parser(importer):
    package = types.ModuleType("dcs_edm_importer")
    package.__path__ = [str(importer)]
    sys.modules["dcs_edm_importer"] = package
    from dcs_edm_importer.edm.parser import EDMFileParser

    class SiteParser(EDMFileParser):
        def __init__(self, stream):
            super().__init__(stream)
            self.sites = []

        def _root_node(self):
            result = super()._root_node()
            self.root_arguments_offset = self.r.tell() - 4
            return result

        def _site(self):
            offset = self.r.tell()
            value = self.r.uint()
            self.sites.append((offset, value))
            return value

        def _read_pos_arg_entry(self):
            arg, count = self._site(), self.r.uint()
            return arg, [self._key(self.r.double(), self.r.doubles(3)) for _ in range(count)]

        def _read_rot_arg_entry(self):
            arg, count = self._site(), self.r.uint()
            return arg, [self._key(self.r.double(), self.r.quaternion_xyzw()) for _ in range(count)]

        def _read_scale_arg_entry(self):
            arg, count_a = self._site(), self.r.uint()
            keys_a = [self._key(self.r.double(), self.r.doubles(4)) for _ in range(count_a)]
            count_b = self.r.uint()
            return arg, (keys_a, [self._key(self.r.double(), self.r.doubles(3)) for _ in range(count_b)])

        def _anim_prop_float(self):
            return self._anim_property(self.r.float32)

        def _anim_prop_vec2f(self):
            return self._anim_property(lambda: self.r.floats(2))

        def _anim_prop_vec3f(self):
            return self._anim_property(lambda: self.r.floats(3))

        def _anim_property(self, reader):
            name = self.r.string()
            arg = self._site()
            return self._types.AnimatedProperty(name=name, argument=arg, keys=self._read_keyframe_list(reader))

        def _argument_property(self):
            name = self.r.string()
            return self._types.ArgumentProperty(name=name, argument=self._site())

    from dcs_edm_importer.edm import types as edm_types

    SiteParser._types = edm_types
    SiteParser._key = staticmethod(edm_types.AnimatedKey)
    return SiteParser


def remap(path, parser_class):
    data = bytearray(path.read_bytes())
    parser = parser_class(io.BytesIO(bytes(data)))
    messages = io.StringIO()
    with contextlib.redirect_stdout(messages):
        model = parser.parse()
    if messages.getvalue() or parser.r.remaining():
        raise ValueError(f"Incomplete EDM parse: {path.name}")
    for node in model.nodes:
        for argument, _ in getattr(node, "vis_data", []) or []:
            if argument in REMAP:
                raise ValueError(f"Visibility track on remapped argument {argument}: {path.name}/{node.name}")
    changed = {}
    for offset, value in parser.sites:
        if value in REMAP:
            struct.pack_into("<I", data, offset, REMAP[value])
            changed[value] = changed.get(value, 0) + 1
    highest = max(REMAP.get(value, value) for _, value in parser.sites)
    declared = struct.unpack_from("<I", data, parser.root_arguments_offset)[0]
    if declared <= highest:
        struct.pack_into("<I", data, parser.root_arguments_offset, highest + 1)
        changed["argument_count"] = (declared, highest + 1)
    return bytes(data), changed


def main():
    options = argparse.ArgumentParser()
    options.add_argument("--importer", type=Path, required=True)
    options.add_argument("--apply", action="store_true")
    options.add_argument("--shapes", type=Path, default=Path(__file__).resolve().parent.parent / "Shapes")
    options = options.parse_args()
    parser_class = load_parser(options.importer)
    for name in MODELS:
        path = options.shapes / name
        data, changed = remap(path, parser_class)
        print(f"{name}: {changed or 'nothing to remap'}")
        if changed and options.apply:
            path.write_bytes(data)
            _, remaining = remap(path, parser_class)
            if remaining:
                raise ValueError(f"Unexpected leftover arguments after remapping {name}: {remaining}")


if __name__ == "__main__":
    main()
