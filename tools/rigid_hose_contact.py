"""Keep folding rotations fixed while the deployed hose compresses in contact."""
import argparse
import struct
from pathlib import Path
import numpy as np
from build_damage import read_model
from orient_drogue_connector import load_parser, sample, MODELS


def encode(argument,values):
    return struct.pack("<II",argument,len(values))+b"".join(struct.pack("<d4d",frame,value[1],value[2],value[3],value[0]) for frame,value in values)


def patch(data,name,parser_class):
    _,model,parser=read_model(data,parser_class);patches=[]
    for node in model.nodes:
        if "refuelling_probe" not in node.name:continue
        for argument,keys in getattr(node,"rot_data",[]):
            if argument not in (42,71) or len(keys)==1:continue
            full=sample(keys,1,True)
            if all(np.allclose(sample(keys,e,True),full,atol=1e-8) for e in (.7,.75,.8,.9,.95,1)):continue
            original=encode(argument,[(k.frame,k.value) for k in keys])
            values={k.frame:(full if k.frame>=.7 else k.value) for k in keys}
            values[.69]=sample(keys,.69,True);values[.7]=full;values[1.0]=full
            replacement=encode(argument,sorted(values.items()))
            start,end=parser.records[id(node)];offset=data.find(original,start,end)
            if offset<0 or data.find(original,offset+1,end)>=0:raise ValueError(f"Ambiguous rotation record: {name}")
            patches.append((offset,offset+len(original),replacement))
    output=bytearray(data)
    for start,end,value in sorted(patches,reverse=True):output[start:end]=value
    read_model(bytes(output),parser_class)
    return bytes(output),len(patches)


def main():
    options=argparse.ArgumentParser();options.add_argument("--importer",type=Path,required=True)
    options.add_argument("--apply",action="store_true");options.add_argument("--shapes",type=Path,default=Path(__file__).resolve().parent.parent/"Shapes")
    options=options.parse_args();parser_class,_=load_parser(options.importer);results=[]
    for name in MODELS:
        path=options.shapes/name;data,count=patch(path.read_bytes(),name,parser_class)
        if patch(data,name,parser_class)!=(data,0):raise ValueError("Not idempotent")
        print(f"{name}: {count} contact rotations {'fixed' if options.apply else 'to fix'}")
        results.append((path,data,count))
    if options.apply:
        for path,data,count in results:
            if count:path.write_bytes(data)


if __name__=="__main__":main()
