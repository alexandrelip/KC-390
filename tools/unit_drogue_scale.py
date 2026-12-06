"""Give the drogue connector unit scale while keeping basket geometry unchanged."""
import argparse
import struct
from pathlib import Path

import numpy as np

from build_damage import read_model, encode_vertices
from orient_drogue_connector import load_parser, world, matrix

MODELS=("KC-390.edm","KC-390_lod01.edm","KC-390_lod02.edm","KC-390_lod03.edm")
BASKETS={"as_refuelling_probe_le_ex.015","as_refuelling_probe_le_ex.031"}


def patch(data,name,parser_class,edm_types):
    _,model,parser=read_model(data,parser_class)
    patches=[]; changed=set()
    for index,node in enumerate(model.nodes):
        if node.name not in BASKETS:continue
        base=matrix(node.base.matrix)
        scales=np.linalg.norm(base[:3,:3],axis=0)
        if np.allclose(scales,1,atol=1e-6):continue
        if not np.allclose(scales,0.7634958,atol=1e-6):raise ValueError(f"Unexpected basket scale: {name}")
        base[:3,:3]/=scales
        start,_=parser.records[id(node)]; offset=parser.headers[start]
        assert np.allclose(struct.unpack_from("<16d",data,offset),node.base.matrix)
        patches.append((offset,offset+128,struct.pack("<16d",*base.T.flatten())))
        changed.add(index)
    if not changed:return data,0
    interim=bytearray(data)
    for start,end,value in patches:interim[start:end]=value
    _,scaled,_=read_model(bytes(interim),parser_class)
    def affected(index):
        while index>=0:
            if index in changed:return True
            index=model.nodes[index].parent_idx
        return False
    correction={}
    for render in model.render_nodes:
        vertices=list(render.vertex_data); touched=False
        for i,vertex in enumerate(vertices):
            parent=render.parents[int(vertex[3])].node
            if not affected(parent):continue
            if parent not in correction:
                old=world(parent,model.nodes,edm_types,{42:1,71:1})
                new=world(parent,scaled.nodes,edm_types,{42:1,71:1})
                correction[parent]=np.linalg.solve(new,old)
            point=correction[parent] @ np.array([*vertex[:3],1.0])
            vertices[i]=tuple(point[:3])+vertex[3:]; touched=True
        if touched:
            start,end=parser.records[id(render.vertex_data)]
            if data[start:end]!=encode_vertices(render.vertex_data):raise ValueError(f"Unexpected vertices: {name}")
            patches.append((start,end,encode_vertices(vertices)))
    output=bytearray(data)
    for start,end,value in sorted(patches,reverse=True):output[start:end]=value
    _,updated,_=read_model(bytes(output),parser_class)
    for before,after in zip(model.render_nodes,updated.render_nodes):
        for old,new in zip(before.vertex_data,after.vertex_data):
            if old==new:continue
            parent=before.parents[int(old[3])].node
            a=world(parent,model.nodes,edm_types,{42:1,71:1}) @ np.array([*old[:3],1])
            b=world(parent,updated.nodes,edm_types,{42:1,71:1}) @ np.array([*new[:3],1])
            if not np.allclose(a,b,atol=1e-5):raise ValueError(f"Basket moved: {name}")
    return bytes(output),len(changed)


def main():
    options=argparse.ArgumentParser()
    options.add_argument("--importer",type=Path,required=True)
    options.add_argument("--apply",action="store_true")
    options.add_argument("--shapes",type=Path,default=Path(__file__).resolve().parent.parent/"Shapes")
    options=options.parse_args(); parser_class,edm_types=load_parser(options.importer)
    results=[]
    for name in MODELS:
        path=options.shapes/name; data,count=patch(path.read_bytes(),name,parser_class,edm_types)
        if patch(data,name,parser_class,edm_types)!=(data,0):raise ValueError("Not idempotent")
        print(f"{name}: {count} basket frames {'normalized' if options.apply else 'to normalize'}; geometry retained")
        results.append((path,data,count))
    if options.apply:
        for path,data,count in results:
            if count:path.write_bytes(data)


if __name__=="__main__":main()
