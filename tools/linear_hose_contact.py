"""Match native KC-130 hose compression travel near full extension."""
import argparse
import struct
from pathlib import Path

import numpy as np

from build_damage import read_model
from orient_drogue_connector import load_parser, world, matrix, sample

MODELS=("KC-390.edm","KC-390_lod01.edm","KC-390_lod02.edm","KC-390_lod03.edm")
HOSES={"al_refuelling_probe_le_ex":(42,"Drogue1"),"al_refuelling_probe_ld_ex":(71,"Drogue2")}
TRAVEL=np.array([25.164152145385742,3.7336928844451904,0.0])


def encode(argument,keys):
    return struct.pack("<II",argument,len(keys))+b"".join(struct.pack("<d3d",frame,*value) for frame,value in keys)


def patch(data,name,parser_class,edm_types):
    _,model,parser=read_model(data,parser_class)
    patches=[]
    connectors={c.name:c for c in model.connectors}
    for index,node in enumerate(model.nodes):
        if node.name not in HOSES:continue
        argument,connector_name=HOSES[node.name]
        connector=connectors[connector_name]
        full=world(connector.parent,model.nodes,edm_types,{argument:1})[:3,3]
        frames={0.70,0.75,0.80,0.85,0.90,0.95,0.97,0.99,1.0}
        for candidate_index,candidate in enumerate(model.nodes):
            cursor=candidate_index
            while cursor>=0 and cursor!=index:cursor=model.nodes[cursor].parent_idx
            if cursor!=index:continue
            for a,track in getattr(candidate,"pos_data",[]):
                if a==argument:frames.update(k.frame for k in track if .7<=k.frame<=1)
        frames=tuple(sorted(frames))
        if all(np.allclose(world(connector.parent,model.nodes,edm_types,{argument:e})[:3,3],full+TRAVEL*(1-e),atol=1e-6,rtol=0) for e in frames):continue
        if len(node.pos_data)!=1 or node.pos_data[0][0]!=argument or node.rot_data or node.scale_data:
            raise ValueError(f"Unexpected extension root: {name}/{node.name}")
        keys=node.pos_data[0][1]
        original=encode(argument,[(k.frame,k.value) for k in keys])
        converted={k.frame:np.array(k.value) for k in keys}
        parent=world(node.parent_idx,model.nodes,edm_types,{argument:1})
        axes=parent[:3,:3] @ matrix(node.base.matrix)[:3,:3]
        converted[0.69]=sample(keys,0.69)
        for e in (*frames,1.0):
            current=world(connector.parent,model.nodes,edm_types,{argument:e})[:3,3]
            delta=full+TRAVEL*(1-e)-current
            converted[e]=sample(keys,e)+np.linalg.solve(axes,delta)
        replacement=encode(argument,sorted(converted.items()))
        start,end=parser.records[id(node)]
        offset=data.find(original,start,end)
        if offset<0 or data.find(original,offset+1,end)>=0:raise ValueError(f"Ambiguous extension record: {name}")
        patches.append((offset,offset+len(original),replacement))
    output=bytearray(data)
    for start,end,replacement in sorted(patches,reverse=True):output[start:end]=replacement
    _,updated,_=read_model(bytes(output),parser_class)
    for connector in model.connectors:
        argument=42 if connector.name=="Drogue1" else 71
        for e in (0.0,0.5,0.69,1.0):
            if not np.allclose(world(connector.parent,model.nodes,edm_types,{argument:e}),world(connector.parent,updated.nodes,edm_types,{argument:e}),atol=1e-6):
                raise ValueError(f"Non-contact pose changed: {name}")
    return bytes(output),len(patches)


def main():
    options=argparse.ArgumentParser()
    options.add_argument("--importer",required=True,type=Path)
    options.add_argument("--apply",action="store_true")
    options.add_argument("--shapes",type=Path,default=Path(__file__).resolve().parent.parent/"Shapes")
    options=options.parse_args();parser_class,edm_types=load_parser(options.importer)
    results=[]
    for name in MODELS:
        path=options.shapes/name;data,count=patch(path.read_bytes(),name,parser_class,edm_types)
        if patch(data,name,parser_class,edm_types)!=(data,0):raise ValueError("Not idempotent")
        print(f"{name}: {count} hose contact tracks {'calibrated' if options.apply else 'to calibrate'}")
        results.append((path,data,count))
    if options.apply:
        for path,data,count in results:
            if count:path.write_bytes(data)


if __name__=="__main__":main()
