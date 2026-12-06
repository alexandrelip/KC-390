"""Reproduce native rotation-base conventions without changing zero-swing poses."""
import argparse
import dataclasses
import struct
from pathlib import Path
import numpy as np
from build_damage import read_model
from orient_drogue_connector import load_parser,world,matrix,local,MODELS
from calibrate_drogue_offset import points


def native_nodes(native):
    result={}
    for connector in native.connectors:
        if connector.name not in ("Drogue1","Drogue2"):continue
        argument=43 if connector.name=="Drogue1" else 47
        index=connector.parent
        while index>=0:
            node=native.nodes[index]
            if any(a==argument for a,_ in getattr(node,"rot_data",[])):break
            index=node.parent_idx
        if index<0:raise ValueError("Missing native rotation ancestor")
        result[connector.name]=node
    return result


def animation(base,tracks):
    result=(struct.pack("<16d",*base.matrix)+struct.pack("<3d",*base.position)
            +struct.pack("<4d",base.quat1[1],base.quat1[2],base.quat1[3],base.quat1[0])
            +struct.pack("<4d",base.quat2[1],base.quat2[2],base.quat2[3],base.quat2[0])
            +struct.pack("<3d",*base.scale)+struct.pack("<II",0,len(tracks)))
    for arg,keys in tracks:
        result+=struct.pack("<II",arg,len(keys))+b"".join(struct.pack("<d4d",k.frame,k.value[1],k.value[2],k.value[3],k.value[0]) for k in keys)
    return result+struct.pack("<I",0)


def patch(data,name,parser_class,edm_types,native,own,reference):
    _,model,parser=read_model(data,parser_class);natives=native_nodes(native);patches=[]
    for connector,label,rootname in (("Drogue1","KC390_HOSE_SWING_L","al_refuelling_probe_le_ex"),("Drogue2","KC390_HOSE_SWING_R","al_refuelling_probe_ld_ex")):
        swing=next(n for n in model.nodes if n.name==label);root=next(n for n in model.nodes if n.name==rootname);source=natives[connector]
        parent=world(swing.parent_idx,model.nodes,edm_types,{})
        native_parent=world(source.parent_idx,native.nodes,edm_types,{})
        delta=np.eye(4);delta[:3,3]=own[connector]-reference[connector]
        base_matrix=np.linalg.inv(parent)@delta@native_parent@matrix(source.base.matrix)
        base=dataclasses.replace(source.base,matrix=tuple(base_matrix.T.flatten()))
        wanted=dataclasses.replace(swing,base=base,rot_data=source.rot_data)
        old_zero=local(swing,edm_types,{});new_zero=local(wanted,edm_types,{})
        corrected=np.linalg.inv(new_zero)@old_zero@matrix(root.base.matrix)
        start,end=parser.records[id(swing)];offset=parser.headers[start]
        record=animation(base,source.rot_data)
        if data[offset:end]==record:continue
        patches.append((offset,end,record))
        start,_=parser.records[id(root)];offset=parser.headers[start]
        patches.append((offset,offset+128,struct.pack("<16d",*corrected.T.flatten())))
    output=bytearray(data)
    for start,end,value in sorted(patches,reverse=True):output[start:end]=value
    _,updated,_=read_model(bytes(output),parser_class)
    for connector in model.connectors:
        if not np.allclose(world(connector.parent,model.nodes,edm_types,{42:1,71:1}),world(connector.parent,updated.nodes,edm_types,{42:1,71:1}),atol=1e-5):raise ValueError("Full-extension pose changed")
    return bytes(output),len(patches)//2


def main():
    parser=argparse.ArgumentParser();parser.add_argument("--importer",type=Path,required=True);parser.add_argument("--apply",action="store_true")
    parser.add_argument("--root",type=Path,default=Path(__file__).resolve().parent.parent)
    parser.add_argument("--reference-model",type=Path,default=Path(r"D:\Program Files\DCS World\CoreMods\aircraft\AV8BNA\Shapes\KC130\kc-130_lod0.edm"))
    parser.add_argument("--reference-entry",type=Path,default=Path(r"D:\Program Files\DCS World\CoreMods\aircraft\AV8BNA\KC130.lua"))
    args=parser.parse_args();parser_class,edm_types=load_parser(args.importer)
    _,native,_=read_model(args.reference_model,parser_class);own=points(args.root/"Entry"/"KC-390.lua");reference=points(args.reference_entry);results=[]
    for name in MODELS:
        path=args.root/"Shapes"/name;data,count=patch(path.read_bytes(),name,parser_class,edm_types,native,own,reference)
        if patch(data,name,parser_class,edm_types,native,own,reference)!=(data,0):raise ValueError("Not idempotent")
        print(f"{name}: {count} native rotation bases {'applied' if args.apply else 'to apply'}");results.append((path,data,count))
    if args.apply:
        for path,data,count in results:
            if count:path.write_bytes(data)


if __name__=="__main__":main()
