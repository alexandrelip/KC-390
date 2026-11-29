import argparse
import contextlib
import dataclasses
import hashlib
import io
import json
import struct
import sys
from collections import defaultdict
from pathlib import Path

GLASS = "kc-390_glass"
GOLD = "kc-390_glass_gold"
# Distance in millimetres that each layer is lifted along its outward direction: (glass, gold).
LAYER_OFFSETS_MM = {
    "KC-390.edm": (10, 20),
    "KC-390_NoseCone.edm": (10, 20),
    "KC-390_lod01.edm": (30, 60),
    "KC-390_lod02.edm": (80, 160),
    "KC-390_lod03.edm": (160, 320),
}
# A lifted layer may use at most this share of the free space in front of it, so it never reaches other geometry.
CLEARANCE_SHARE = {GLASS: 0.3, GOLD: 0.6}
RAY_START = 0.0001
BLEND_ALPHA = 1
POSITION_KEY_SCALE = 10000
CLUSTER_MINIMUM_DOT = 0.5
COINCIDENT_LIMIT = 0.0001
SEPARATED_LIMIT = 0.0005
MINIMUM_SEPARATED_FRACTION = 0.97


def read_model(data, parser_class):
    class RecordingParser(parser_class):
        def __init__(self, stream):
            super().__init__(stream)
            self.vertex_floats = {}
            self.blending_offsets = []
            self.material_slot = None

        def _read_vertex_data(self):
            count_at = self.r.tell()
            result = super()._read_vertex_data()
            if result:
                self.vertex_floats[id(result)] = count_at + 8
            return result

        def _read_material(self):
            self.blending_offsets.append(None)
            return super()._read_material()

        def _apply_material_key(self, material, key):
            if key == "BLENDING":
                self.blending_offsets[-1] = self.r.tell()
            return super()._apply_material_key(material, key)

    parser = RecordingParser(io.BytesIO(data))
    messages = io.StringIO()
    with contextlib.redirect_stdout(messages):
        model = parser.parse()
    if messages.getvalue() or parser.r.remaining():
        raise ValueError(f"EDM was not parsed completely: {messages.getvalue()}")
    return model, parser


def normalized(values):
    length = sum(value * value for value in values) ** 0.5
    return tuple(value / length for value in values) if length > 1e-9 else None


def plan_offsets(model, glass_millimetres, gold_millimetres, matrices):
    from mathutils import Vector

    distances = {GLASS: glass_millimetres / 1000, GOLD: gold_millimetres / 1000}
    groups = defaultdict(list)
    for render_index, render in enumerate(model.render_nodes):
        material = model.root.materials[render.material_id]
        if material.name not in distances:
            continue
        if material.vertex_format.channels[:2] != (4, 3):
            raise ValueError("Expected position+parent and normal vertex channels")
        # The exported vertex normals of a few tiny glass fragments are inconsistent, so directions come from
        # the triangles; the stored normals only decide which side of each triangle is the outside.
        accumulated = [[0.0, 0.0, 0.0] for _ in render.vertex_data]
        for offset in range(0, len(render.index_data), 3):
            corners = render.index_data[offset:offset + 3]
            a, b, c = (render.vertex_data[index] for index in corners)
            edge_one = [b[axis] - a[axis] for axis in range(3)]
            edge_two = [c[axis] - a[axis] for axis in range(3)]
            face = [edge_one[1] * edge_two[2] - edge_one[2] * edge_two[1],
                    edge_one[2] * edge_two[0] - edge_one[0] * edge_two[2],
                    edge_one[0] * edge_two[1] - edge_one[1] * edge_two[0]]
            stored = [a[4 + axis] + b[4 + axis] + c[4 + axis] for axis in range(3)]
            if sum(left * right for left, right in zip(face, stored)) < 0:
                face = [-value for value in face]
            for index in corners:
                for axis in range(3):
                    accumulated[index][axis] += face[axis]
        for vertex_index, vertex in enumerate(render.vertex_data):
            node = render.parents[int(vertex[3])].node
            scale = [matrices[node].col[axis].xyz.length for axis in range(3)]
            if any(abs(value - 1) > 1e-6 for value in scale):
                raise ValueError("Glass parent has a scale; offsets would not be metric")
            direction = normalized(accumulated[vertex_index]) or normalized(vertex[4:7])
            if direction is None:
                raise ValueError("Glass vertex has neither a face nor a stored normal")
            key = (node, *(round(coordinate * POSITION_KEY_SCALE) for coordinate in vertex[:3]))
            groups[key].append((render_index, vertex_index, direction, distances[material.name]))
    moves = {}
    obstructed = set()
    obstacles = obstacle_tree(model, matrices)
    for members in groups.values():
        clusters = []
        for member in members:
            for cluster in clusters:
                if sum(a * b for a, b in zip(member[2], cluster[0][2])) > CLUSTER_MINIMUM_DOT:
                    cluster.append(member)
                    break
            else:
                clusters.append([member])
        for cluster in clusters:
            direction = normalized(tuple(sum(member[2][axis] for member in cluster) for axis in range(3)))
            if direction is None:
                direction = cluster[0][2]
            for render_index, vertex_index, _, distance in cluster:
                render = model.render_nodes[render_index]
                vertex = render.vertex_data[vertex_index]
                material = model.root.materials[render.material_id].name
                matrix = matrices[render.parents[int(vertex[3])].node]
                origin = matrix @ Vector(vertex[:3])
                world_direction = matrix.to_3x3() @ Vector(direction)
                reach = distance / CLEARANCE_SHARE[material]
                hit = obstacles.ray_cast(origin + world_direction * RAY_START, world_direction, reach)
                if hit[0] is not None:
                    distance = min(distance, CLEARANCE_SHARE[material] * hit[3])
                    if CLEARANCE_SHARE[GLASS] * hit[3] < SEPARATED_LIMIT:
                        obstructed.add((render_index, vertex_index))
                moves[(render_index, vertex_index)] = tuple(component * distance for component in direction)
    return moves, obstructed


def obstacle_tree(model, matrices):
    from mathutils import Vector
    from mathutils.bvhtree import BVHTree

    vertices, polygons = [], []
    for render in model.render_nodes:
        if model.root.materials[render.material_id].name in (GLASS, GOLD) or not hasattr(render, "parents"):
            continue
        base = len(vertices)
        vertices.extend(matrices[render.parents[int(vertex[3])].node] @ Vector(vertex[:3]) for vertex in render.vertex_data)
        polygons.extend(
            (base + render.index_data[offset], base + render.index_data[offset + 1], base + render.index_data[offset + 2])
            for offset in range(0, len(render.index_data), 3)
        )
    return BVHTree.FromPolygons(vertices, polygons)


def layer_separation(model, matrices):
    from mathutils import Vector
    from mathutils.bvhtree import BVHTree

    meshes = {GLASS: ([], []), GOLD: ([], [])}
    for render in model.render_nodes:
        material = model.root.materials[render.material_id]
        if material.name not in meshes:
            continue
        vertices, polygons = meshes[material.name]
        for offset in range(0, len(render.index_data), 3):
            corners = []
            for index in render.index_data[offset:offset + 3]:
                vertex = render.vertex_data[index]
                corners.append(len(vertices))
                vertices.append(matrices[render.parents[int(vertex[3])].node] @ Vector(vertex[:3]))
            polygons.append(tuple(corners))
    glass_tree = BVHTree.FromPolygons(*meshes[GLASS])
    distances = []
    for a, b, c in meshes[GOLD][1]:
        vertices = meshes[GOLD][0]
        distances.append(glass_tree.find_nearest((vertices[a] + vertices[b] + vertices[c]) / 3)[3])
    exact = [value for value in distances if value < COINCIDENT_LIMIT]
    return {
        "gold_triangles": len(distances),
        "coincident_with_glass": len(exact),
        "distances": distances,
    }


def world_matrices(model):
    from dcs_edm_importer.blender.transforms import world_matrix_for_node

    from build_damage import neutral_nodes

    nodes = neutral_nodes(model.nodes)
    return [world_matrix_for_node(index, nodes) for index in range(len(nodes))]


def fix_model(data, parser_class, name):
    glass_millimetres, gold_millimetres = LAYER_OFFSETS_MM[name]
    model, parser = read_model(data, parser_class)
    material_slots = {material.name: index for index, material in enumerate(model.root.materials)}
    if GLASS not in material_slots or GOLD not in material_slots:
        raise ValueError(f"Glass materials are missing: {name}")
    matrices = world_matrices(model)
    before = layer_separation(model, matrices)
    if before["coincident_with_glass"] < 0.9 * before["gold_triangles"]:
        raise ValueError(f"Glass layers are already separated or differ from the expected exporter output: {name} {before}")
    moves, obstructed = plan_offsets(model, glass_millimetres, gold_millimetres, matrices)
    result = bytearray(data)
    for render_index, render in enumerate(model.render_nodes):
        if model.root.materials[render.material_id].name not in (GLASS, GOLD):
            continue
        stride = len(render.vertex_data[0])
        start = parser.vertex_floats[id(render.vertex_data)]
        for vertex_index, vertex in enumerate(render.vertex_data):
            offset = start + vertex_index * stride * 4
            if struct.unpack_from("<3f", data, offset) != tuple(struct.unpack("<3f", struct.pack("<3f", *vertex[:3]))):
                raise ValueError("Vertex offset does not match the parsed position")
            move = moves[(render_index, vertex_index)]
            struct.pack_into("<3f", result, offset, *(vertex[axis] + move[axis] for axis in range(3)))
    for layer in (GLASS, GOLD):
        blending_offset = parser.blending_offsets[material_slots[layer]]
        if data[blending_offset] != 0:
            raise ValueError(f"The {layer} layer is not the opaque exporter material: {name}")
        result[blending_offset] = BLEND_ALPHA
    result = bytes(result)

    updated, parser_again = read_model(result, parser_class)
    matrices_again = world_matrices(updated)
    after = layer_separation(updated, matrices_again)
    stacked = [index for index, value in enumerate(before["distances"]) if value < COINCIDENT_LIMIT]
    gold_vertices = []
    for render_index, render in enumerate(model.render_nodes):
        if model.root.materials[render.material_id].name == GOLD:
            for offset in range(0, len(render.index_data), 3):
                gold_vertices.append([(render_index, index) for index in render.index_data[offset:offset + 3]])
    # Space right in front of a glass vertex can be only a millimetre or two (a layer hidden under the skin).
    free = [index for index in stacked if not any(vertex in obstructed for vertex in gold_vertices[index])]
    separated = [index for index in free if after["distances"][index] >= SEPARATED_LIMIT]
    if len(separated) < MINIMUM_SEPARATED_FRACTION * len(free):
        raise ValueError(f"Glass layers are still too close: {name} {len(separated)}/{len(free)}")
    ordered = sorted(after["distances"][index] for index in free)
    after = {"gold_triangles": after["gold_triangles"], "stacked_triangles": len(stacked),
             "obstructed_triangles": len(stacked) - len(free), "separated_triangles": len(separated),
             "median_distance_m": ordered[len(ordered) // 2], "tenth_percentile_distance_m": ordered[len(ordered) // 10]}
    before = {key: value for key, value in before.items() if key != "distances"}
    if len(result) != len(data) or any(updated.root.materials[material_slots[layer]].blending != BLEND_ALPHA for layer in (GLASS, GOLD)):
        raise ValueError(f"Unexpected model layout change: {name}")
    for field in dataclasses.fields(updated.root):
        if field.name != "materials" and getattr(updated.root, field.name) != getattr(model.root, field.name):
            raise ValueError("Model root changed")
    for old, new in zip(model.root.materials, updated.root.materials):
        if old.name in (GLASS, GOLD):
            if dataclasses.replace(old, blending=BLEND_ALPHA) != new:
                raise ValueError("A glass material changed beyond its blending flag")
        elif old != new:
            raise ValueError(f"Material changed: {old.name}")
    if model.nodes != updated.nodes or model.connectors != updated.connectors or model.shell_nodes != updated.shell_nodes:
        raise ValueError("Scene graph changed")
    for old, new in zip(model.render_nodes, updated.render_nodes):
        glass_layer = model.root.materials[old.material_id].name in (GLASS, GOLD)
        if (old.index_data, old.parents, old.material_id) != (new.index_data, new.parents, new.material_id):
            raise ValueError("Triangle topology changed")
        if not glass_layer and old != new:
            raise ValueError("A non-glass render node changed")
        if glass_layer:
            for before_vertex, after_vertex in zip(old.vertex_data, new.vertex_data):
                if before_vertex[3:] != after_vertex[3:]:
                    raise ValueError("Glass normals, UVs or parent selectors changed")
    return result, {
        "glass_mm": glass_millimetres, "gold_mm": gold_millimetres,
        "vertices_moved": len(moves), "before": before, "after": after,
        "original_sha256": hashlib.sha256(data).hexdigest(), "sha256": hashlib.sha256(result).hexdigest(),
    }


def main():
    parser = argparse.ArgumentParser(description="Make the KC-390 glass see-through and separate its coincident glass and gold layers that z-fight in DCS.")
    parser.add_argument("--importer", type=Path, required=True, help="The dcs_edm_importer directory")
    parser.add_argument("--source", type=Path, required=True, help="Original Shapes directory")
    parser.add_argument("--output", type=Path, required=True, help="New staging directory; sources are never overwritten")
    arguments = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
    options = parser.parse_args(arguments)
    sys.path.insert(0, str(options.importer.parent))
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    from dcs_edm_importer.edm.parser import EDMFileParser

    if options.output.exists():
        raise FileExistsError(f"Refusing to reuse staging directory: {options.output}")
    staged, report = [], {}
    for name in LAYER_OFFSETS_MM:
        source = options.source / name
        original = source.read_bytes()
        updated, details = fix_model(original, EDMFileParser, name)
        if source.read_bytes() != original:
            raise ValueError(f"Source changed during validation: {source}")
        staged.append((name, updated))
        report[name] = details
        print(f"PASS: {name}: {details['vertices_moved']} glass vertices lifted up to {details['glass_mm']}/{details['gold_mm']} mm; "
              f"glass and gold blended; {details['after']['separated_triangles']} of {details['after']['stacked_triangles']} stacked triangles separated "
              f"({details['after']['obstructed_triangles']} hidden under other geometry; median "
              f"{details['after']['median_distance_m'] * 1000:.1f} mm, 10th percentile "
              f"{details['after']['tenth_percentile_distance_m'] * 1000:.1f} mm); same size and topology")
    options.output.mkdir(parents=True)
    for name, data in staged:
        (options.output / name).write_bytes(data)
    (options.output / "glass-zfight-fix.json").write_text(json.dumps(report, indent=2), encoding="utf-8")
    print(f"Staged models and manifest: {options.output}")


if __name__ == "__main__":
    main()
