import argparse
import contextlib
import dataclasses
import hashlib
import io
import json
import struct
import sys
from collections import OrderedDict
from pathlib import Path

MODELS = (
    "KC-390.edm",
    "KC-390_NoseCone.edm",
    "KC-390_lod01.edm",
    "KC-390_lod02.edm",
    "KC-390_lod03.edm",
)

GLASS_SHADER = "glass_material"
BLEND_ALPHA = 1
BLEND_ALPHA_TEST = 2
NO_SHADOWS = 0

MATERIAL_SPECS = {
    "kc-390_glass": {
        "shader": GLASS_SHADER,
        "blending": BLEND_ALPHA,
        "shadows": NO_SHADOWS,
        "texture_renames": {0: "kc390_glass_s"},
        "uniforms": OrderedDict([
            ("specPower", 0.55),
            ("specFactor", 0.06),
            ("reflectionBlurring", 0.2),
            ("reflectionValue", 0.12),
            ("diffuseValue", 1.0),
            ("opacityValue", 0.45),
        ]),
    },
    # Disable the duplicate outer gold sheet via alpha-test clip (opacityValue=0) so the cockpit has
    # one single clean glass_material surface like A-4E-C / Su-30 / KC-130 instead of double Fresnel darkening.
    "kc-390_glass_gold": {
        "shader": "def_material",
        "blending": BLEND_ALPHA_TEST,
        "shadows": NO_SHADOWS,
        "texture_renames": {0: "kc390_gold_t"},
        "uniforms": OrderedDict([
            ("opacityValue", 0.0),
        ]),
    },
    "kc-390_HUD_glass": {
        "shader": GLASS_SHADER,
        "blending": BLEND_ALPHA,
        "shadows": NO_SHADOWS,
        "texture_renames": {},
        "drop_texture_slots": (8,),
        "uniforms": OrderedDict([
            ("specPower", 0.1),
            ("specFactor", 0.05),
            ("reflectionBlurring", 0.2),
            ("reflectionValue", 0.0),
            ("diffuseValue", 1.0),
            ("opacityValue", 0.10),
        ]),
    },
}


def parse_with_offsets(data, parser_class):
    class OffsetParser(parser_class):
        def __init__(self, stream):
            super().__init__(stream)
            self.string_table_span = None
            self.materials_meta = []

        def _read_string_lookup_table(self):
            start = self.r.tell()
            super()._read_string_lookup_table()
            self.string_table_span = (start, self.r.tell())

        def _read_index_map(self):
            result = super()._read_index_map()
            if result:
                raise ValueError("Expected empty index maps as emitted by the KC-390 exporter")
            return result

        def _read_material(self):
            meta = {
                "blending": None,
                "shadows": None,
                "material_name": None,
                "uv_channels_span": None,
                "textures_span": None,
                "texture_spans": {},
                "textures": {},
                "uniforms_span": None,
            }
            self.materials_meta.append(meta)
            return super()._read_material()

        def _apply_material_key(self, mat, key):
            meta = self.materials_meta[-1]
            if key == "BLENDING":
                meta["blending"] = self.r.tell()
            elif key == "SHADOWS":
                meta["shadows"] = self.r.tell()
            elif key == "MATERIAL_NAME":
                meta["material_name"] = self.r.tell()
            elif key == "TEXTURE_COORDINATES_CHANNELS":
                start = self.r.tell()
                super()._apply_material_key(mat, key)
                meta["uv_channels_span"] = (start, self.r.tell())
                return
            elif key == "TEXTURES":
                start = self.r.tell()
                super()._apply_material_key(mat, key)
                meta["textures_span"] = (start, self.r.tell())
                return
            elif key == "UNIFORMS":
                start = self.r.tell()
                super()._apply_material_key(mat, key)
                meta["uniforms_span"] = (start, self.r.tell())
                return
            return super()._apply_material_key(mat, key)

        def _read_texture(self):
            tex_start = self.r.tell()
            index = self.r.uint()
            sentinel = self.r.int32()
            if sentinel != -1:
                raise ValueError(f"Unexpected texture sentinel {sentinel}")
            name_offset = self.r.tell()
            name = self.r.string()
            self.r.uints(4)
            matrix = self.r.matrixf()
            self.materials_meta[-1]["textures"][index] = (name_offset, name)
            self.materials_meta[-1]["texture_spans"][index] = (tex_start, self.r.tell())
            from edm import types as t
            return t.Texture(index=index, name=name, matrix=matrix)

    parser = OffsetParser(io.BytesIO(data))
    messages = io.StringIO()
    with contextlib.redirect_stdout(messages):
        model = parser.parse()
    if messages.getvalue() or parser.r.remaining():
        raise ValueError(f"Incomplete EDM parse: {messages.getvalue()}")
    if model.version != 10:
        raise ValueError(f"Expected EDM v10, got v{model.version}")
    return model, parser


def encode_float_properties(uniforms, string_index):
    prop_type_idx = string_index["model::Property<float>"]
    buf = bytearray(struct.pack("<I", len(uniforms)))
    for name, value in uniforms.items():
        buf.extend(struct.pack("<IIf", prop_type_idx, string_index[name], value))
    return bytes(buf)


def patch_model(data, parser_class, filename):
    model, parser = parse_with_offsets(data, parser_class)
    st_start, st_end = parser.string_table_span
    st_size = struct.unpack_from("<I", data, st_start)[0]
    st_blob = data[st_start + 4:st_end]
    if len(st_blob) != st_size:
        raise ValueError("String table length mismatch")

    if not st_blob.endswith(b"\x00"):
        raise ValueError("Expected NUL-terminated v10 string table")
    # DCS counts only NUL-terminated entries (no extra trailing entry after the final NUL).
    strings = [chunk.decode("utf-8", errors="replace") for chunk in st_blob[:-1].split(b"\x00")]
    string_index = {}
    for idx, text in enumerate(strings):
        if text not in string_index:
            string_index[text] = idx

    needed_strings = [GLASS_SHADER, "model::Property<float>"]
    for spec in MATERIAL_SPECS.values():
        needed_strings.append(spec["shader"])
        needed_strings.extend(spec["texture_renames"].values())
        needed_strings.extend(spec["uniforms"].keys())

    added_strings = []
    for text in needed_strings:
        if text not in string_index:
            string_index[text] = len(strings) + len(added_strings)
            added_strings.append(text)

    if added_strings:
        extra = b"\x00".join(s.encode("utf-8") for s in added_strings) + b"\x00"
        new_st_blob = st_blob + extra
    else:
        new_st_blob = st_blob

    # Collect byte replacements (start, end, replacement_bytes) on original offsets.
    edits = []
    if new_st_blob != st_blob:
        edits.append((st_start, st_end, struct.pack("<I", len(new_st_blob)) + new_st_blob))

    matched = set()
    for mat_index, (material, meta) in enumerate(zip(model.root.materials, parser.materials_meta)):
        spec = MATERIAL_SPECS.get(material.name)
        if spec is None:
            continue
        matched.add(material.name)
        if meta["blending"] is None or meta["shadows"] is None or meta["material_name"] is None or meta["uniforms_span"] is None:
            raise ValueError(f"Missing expected material keys in {filename}:{material.name}")
        edits.append((meta["blending"], meta["blending"] + 1, bytes([spec["blending"]])))
        edits.append((meta["shadows"], meta["shadows"] + 1, bytes([spec["shadows"]])))
        edits.append((meta["material_name"], meta["material_name"] + 4, struct.pack("<I", string_index[spec["shader"]])))
        drop_slots = set(spec.get("drop_texture_slots", ()))
        if drop_slots:
            uv_start, uv_end = meta["uv_channels_span"]
            channels = list(material.texture_coordinates_channels)
            for slot in drop_slots:
                if slot < len(channels):
                    channels[slot] = 0xFFFFFFFF
            edits.append((uv_start, uv_end, struct.pack(f"<I{len(channels)}I", len(channels), *channels)))
            tex_start, tex_end = meta["textures_span"]
            kept = [data[s:e] for slot, (s, e) in meta["texture_spans"].items() if slot not in drop_slots]
            edits.append((tex_start, tex_end, struct.pack("<I", len(kept)) + b"".join(kept)))
        else:
            for slot, new_tex in spec["texture_renames"].items():
                if slot not in meta["textures"]:
                    raise ValueError(f"Texture slot {slot} missing in {filename}:{material.name}")
                tex_offset, _ = meta["textures"][slot]
                edits.append((tex_offset, tex_offset + 4, struct.pack("<I", string_index[new_tex])))
        u_start, u_end = meta["uniforms_span"]
        edits.append((u_start, u_end, encode_float_properties(spec["uniforms"], string_index)))

    if matched != set(MATERIAL_SPECS):
        raise ValueError(f"Missing glass materials in {filename}: {set(MATERIAL_SPECS) - matched}")

    # Verify non-overlapping edits and apply from end to start.
    edits.sort(key=lambda item: item[0])
    for first, second in zip(edits, edits[1:]):
        if first[1] > second[0]:
            raise ValueError(f"Overlapping edits in {filename}: {first[:2]} vs {second[:2]}")

    output = bytearray(data)
    for start, end, replacement in reversed(edits):
        output[start:end] = replacement
    result = bytes(output)

    updated, _ = parse_with_offsets(result, parser_class)
    if updated.nodes != model.nodes or updated.connectors != model.connectors or updated.shell_nodes != model.shell_nodes:
        raise ValueError(f"Scene graph changed in {filename}")
    if updated.render_nodes != model.render_nodes:
        raise ValueError(f"Render geometry changed in {filename}")
    for field in dataclasses.fields(updated.root):
        if field.name != "materials" and getattr(updated.root, field.name) != getattr(model.root, field.name):
            raise ValueError(f"RootNode.{field.name} changed in {filename}")
    for old_mat, new_mat in zip(model.root.materials, updated.root.materials):
        spec = MATERIAL_SPECS.get(old_mat.name)
        if spec is None:
            if old_mat != new_mat:
                raise ValueError(f"Non-glass material changed in {filename}: {old_mat.name}")
            continue
        if new_mat.material_name != spec["shader"] or new_mat.blending != spec["blending"] or new_mat.shadows != spec["shadows"]:
            raise ValueError(f"Material flags did not update in {filename}: {old_mat.name}")
        for slot, expected_tex in spec["texture_renames"].items():
            tex = new_mat.texture_by_index(slot)
            if tex is None or tex.name != expected_tex:
                raise ValueError(f"Texture rename failed in {filename}: {old_mat.name} slot {slot}")
        for key, expected_val in spec["uniforms"].items():
            actual = new_mat.uniforms.get(key)
            if actual is None or abs(actual - expected_val) > 1e-6:
                raise ValueError(f"Uniform {key} mismatch in {filename}:{old_mat.name}: {actual} vs {expected_val}")

    return result, {
        "added_strings": added_strings,
        "original_sha256": hashlib.sha256(data).hexdigest(),
        "sha256": hashlib.sha256(result).hexdigest(),
        "original_bytes": len(data),
        "updated_bytes": len(result),
    }


def main():
    parser = argparse.ArgumentParser(description="Convert KC-390 cockpit glass materials to native DCS glass_material with unique texture names.")
    parser.add_argument("--importer", type=Path, required=True, help="Directory containing the dcs_edm_importer edm package")
    parser.add_argument("--source", type=Path, required=True, help="Original Shapes directory")
    parser.add_argument("--output", type=Path, required=True, help="New staging directory; sources are never overwritten")
    arguments = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
    options = parser.parse_args(arguments)
    sys.path.insert(0, str(options.importer))
    from edm.parser import EDMFileParser

    if options.output.exists():
        raise FileExistsError(f"Refusing to reuse staging directory: {options.output}")
    staged, report = [], {}
    for name in MODELS:
        source = options.source / name
        original = source.read_bytes()
        updated, details = patch_model(original, EDMFileParser, name)
        repeated, _ = patch_model(updated, EDMFileParser, name)
        if repeated != updated:
            raise ValueError(f"Glass shader patch is not idempotent: {name}")
        if source.read_bytes() != original:
            raise ValueError(f"Source modified unexpectedly: {source}")
        staged.append((name, updated))
        report[name] = details
        print(f"PASS: {name}: glass_material + BLENDING=1 + SHADOWS=0 + kc390_glass_s/kc390_gold_t; +{details['updated_bytes'] - details['original_bytes']} bytes; geometry preserved; idempotent")

    options.output.mkdir(parents=True)
    for name, data in staged:
        (options.output / name).write_bytes(data)
    (options.output / "glass-shader-fix.json").write_text(json.dumps(report, indent=2), encoding="utf-8")
    print(f"Staged models and manifest: {options.output}")


if __name__ == "__main__":
    main()
