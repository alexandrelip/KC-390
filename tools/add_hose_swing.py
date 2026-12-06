"""Insert native ArgRotationNodes above the hoses, preserving parent-before-child order."""
import argparse
import bisect
import math
import struct
from pathlib import Path

import numpy as np

from build_damage import read_model, node_header, encode_parents
from orient_drogue_connector import load_parser, world, matrix

MODELS = ("KC-390.edm", "KC-390_lod01.edm", "KC-390_lod02.edm", "KC-390_lod03.edm")
HOSES = {"al_refuelling_probe_le_ex": (42, 43, 44, "KC390_HOSE_SWING_L"),
         "al_refuelling_probe_ld_ex": (71, 47, 48, "KC390_HOSE_SWING_R")}
LATERAL = {-1.0: -0.08482584357261658, 0.0: 0.0, 1.0: 0.0899059921503067}
VERTICAL = {-1.0: -0.08715574443340302, 0.0: 0.0, 1.0: 0.08715574443340302}


def track(argument, axis, table, scale):
    data = bytearray(struct.pack("<II", argument, len(table)))
    for frame, sine in sorted(table.items()):
        sine *= scale
        data.extend(struct.pack("<d4d", frame, *(axis*sine), math.sqrt(1-sine*sine)))
    return bytes(data)


def patch(data, name, parser_class, edm_types, scale=1.0):
    _, model, parser = read_model(data, parser_class)
    names = {node.name for node in model.nodes}
    wanted = {item[3] for item in HOSES.values()}
    if wanted <= names:
        return data, 0
    if names & wanted:
        raise ValueError(f"Partial swing patch: {name}")
    if model.shell_nodes or model.light_nodes or model.extra_render_items:
        raise ValueError(f"Unexpected node-reference categories: {name}")
    roots = {index: HOSES[node.name] for index, node in enumerate(model.nodes) if node.name in HOSES}
    if len(roots) != 2:
        raise ValueError(f"Missing hose roots: {name}")
    positions = sorted(roots)
    def remap(index):
        return index + bisect.bisect_right(positions, index) if index >= 0 else index
    type_index = parser.r.string_table.index("model::ArgRotationNode")
    encoded, parents = [], []
    for index, node in enumerate(model.nodes):
        start, end = parser.records[id(node)]
        record = bytearray(data[start:end])
        if index in roots:
            extension, lateral, vertical, label = roots[index]
            if node.type != "ArgPositionNode":
                raise ValueError(f"Unexpected hose root: {name}/{node.name}")
            parent = world(node.parent_idx, model.nodes, edm_types, {})
            pivot = np.linalg.solve(parent, world(index, model.nodes, edm_types, {extension:1.0})[:,3])[:3]
            base = np.eye(4); base[:3,3] = pivot
            axes = [np.linalg.solve(parent[:3,:3], axis) for axis in ((0,0,-1),(0,1,0))]
            axes = [axis/np.linalg.norm(axis) for axis in axes]
            animation = (struct.pack("<16d", *base.T.flatten()) + struct.pack("<3d",0,0,0)
                         + struct.pack("<8d",0,0,0,1,0,0,0,1) + struct.pack("<3d",1,1,1)
                         + struct.pack("<II",0,2) + track(lateral,axes[0],LATERAL,scale)
                         + track(vertical,axes[1],VERTICAL,scale) + struct.pack("<I",0))
            swing_index = len(parents)
            encoded.append(node_header(type_index,label)+animation)
            parents.append(remap(node.parent_idx))
            adjusted = matrix(node.base.matrix); adjusted[:3,3] -= pivot
            offset = parser.headers[start]-start
            assert np.allclose(struct.unpack_from("<16d",record,offset),node.base.matrix)
            struct.pack_into("<16d",record,offset,*adjusted.T.flatten())
            parent_index = swing_index
        else:
            parent_index = remap(node.parent_idx)
        encoded.append(bytes(record)); parents.append(parent_index)
    root_end = parser.records[id(model.root)][1]
    nodes_end = parser.records[id(model.nodes[-1])][1]
    patches = [(root_end,root_end+4,struct.pack("<I",len(parents))),
               (root_end+4,nodes_end+4*len(model.nodes),b"".join(encoded)+struct.pack(f"<{len(parents)}i",*parents))]
    for render in model.render_nodes:
        start,end = parser.records[id(render.parents)]
        replacement = encode_parents([(remap(p.node),p.index_start,p.damage_arg) for p in render.parents])
        patches.append((start,end,replacement))
    for connector in model.connectors:
        start,_ = parser.records[id(connector)]
        offset = parser.headers[start]
        if struct.unpack_from("<I",data,offset)[0] != connector.parent:
            raise ValueError(f"Unexpected connector record: {name}")
        patches.append((offset,offset+4,struct.pack("<I",remap(connector.parent))))
    output = bytearray(data)
    for start,end,replacement in sorted(patches,reverse=True):
        output[start:end] = replacement
    _, updated, _ = read_model(bytes(output),parser_class)
    if not all(n.parent_idx<i for i,n in enumerate(updated.nodes)):
        raise ValueError(f"Invalid transform topology: {name}")
    for extension in (0.0,0.965,1.0):
        for index in range(len(model.nodes)):
            if not np.allclose(world(index,model.nodes,edm_types,{42:extension,71:extension}),
                               world(remap(index),updated.nodes,edm_types,{42:extension,71:extension}),atol=1e-6):
                raise ValueError(f"Zero-swing pose changed: {name}/{index}")
    return bytes(output),2


def main():
    options=argparse.ArgumentParser()
    options.add_argument("--importer",required=True,type=Path)
    options.add_argument("--apply",action="store_true")
    options.add_argument("--scale",type=float,default=1.0)
    options.add_argument("--shapes",type=Path,default=Path(__file__).resolve().parent.parent/"Shapes")
    options=options.parse_args()
    if not 0 < options.scale <= 1: options.error("scale must be in (0,1]")
    parser_class,edm_types=load_parser(options.importer)
    results=[]
    for name in MODELS:
        path=options.shapes/name
        data,count=patch(path.read_bytes(),name,parser_class,edm_types,options.scale)
        if patch(data,name,parser_class,edm_types,options.scale)!=(data,0): raise ValueError("Not idempotent")
        print(f"{name}: {count} native swing nodes {'added' if options.apply else 'to add'}")
        results.append((path,data,count))
    if options.apply:
        for path,data,count in results:
            if count:path.write_bytes(data)


if __name__=="__main__": main()
