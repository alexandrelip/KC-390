"""Match the native connector insertion offset relative to the Lua basket point."""
import argparse
import re
import struct
from pathlib import Path
import numpy as np
from build_damage import read_model
from orient_drogue_connector import load_parser, world, matrix, MODELS


def points(path):
    text=path.read_text(encoding="utf-8-sig")
    block=re.search(r"refueling_points\s*=\s*\{(.*?)\n\s*\},",text,re.S)
    values=re.findall(r"pos\s*=\s*\{([^}]+)\}",block.group(1))
    if len(values)!=2:raise ValueError("Expected two basket points")
    return {"Drogue"+str(i+1):np.array([float(v) for v in value.split(",")]) for i,value in enumerate(values)}


def patch(data,name,parser_class,edm_types,own_points,offsets):
    _,model,parser=read_model(data,parser_class)
    output=bytearray(data);count=0
    for connector in model.connectors:
        if connector.name not in offsets:continue
        node=model.nodes[connector.parent]
        parent=world(node.parent_idx,model.nodes,edm_types,{42:1,71:1})
        transform=matrix(node.matrix)
        wanted=own_points[connector.name]+offsets[connector.name]
        if np.allclose((parent@transform)[:3,3],wanted,atol=3e-6,rtol=0):continue
        transform[:3,3]=np.linalg.solve(parent[:3,:3],wanted-parent[:3,3])
        end=parser.records[id(node)][1]
        struct.pack_into("<16d",output,end-128,*transform.T.flatten());count+=1
    return bytes(output),count


def main():
    options=argparse.ArgumentParser()
    options.add_argument("--importer",required=True,type=Path)
    options.add_argument("--reference-model",type=Path,default=Path(r"D:\Program Files\DCS World\CoreMods\aircraft\AV8BNA\Shapes\KC130\kc-130_lod0.edm"))
    options.add_argument("--reference-entry",type=Path,default=Path(r"D:\Program Files\DCS World\CoreMods\aircraft\AV8BNA\KC130.lua"))
    options.add_argument("--apply",action="store_true")
    options.add_argument("--root",type=Path,default=Path(__file__).resolve().parent.parent)
    options=options.parse_args();parser_class,edm_types=load_parser(options.importer)
    _,native,_=read_model(options.reference_model,parser_class)
    reference=points(options.reference_entry)
    offsets={c.name:world(c.parent,native.nodes,edm_types,{42:1,71:1})[:3,3]-reference[c.name] for c in native.connectors if c.name in reference}
    own=points(options.root/"Entry"/"KC-390.lua");results=[]
    for name in MODELS:
        path=options.root/"Shapes"/name
        data,count=patch(path.read_bytes(),name,parser_class,edm_types,own,offsets)
        if patch(data,name,parser_class,edm_types,own,offsets)!=(data,0):raise ValueError("Not idempotent")
        print(f"{name}: {count} native insertion offsets {'applied' if options.apply else 'to apply'}")
        results.append((path,data,count))
    if options.apply:
        for path,data,count in results:
            if count:path.write_bytes(data)


if __name__=="__main__":main()
