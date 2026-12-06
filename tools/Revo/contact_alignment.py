"""Measure native contact events against the exact visible drogue geometry flown."""
import json
import re
import sys
from pathlib import Path
import numpy as np
sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from build_damage import read_model
from calibrate_drogue_offset import points
from orient_drogue_connector import load_parser, world

IMPORTER=Path(r"D:\Desenvolvimento\BACKUP\Demais\DCS-EDM-Blender-Importer\dcs_edm_importer")

def measure(folder):
    meta_path=folder/"geometry.json"
    if not meta_path.exists():return {"verified":False,"reason":"No exact flown geometry provenance","events":[]}
    if not (folder/"qa9-server.log").exists():return {"verified":False,"reason":"No native event log","events":[]}
    meta=json.loads(meta_path.read_text(encoding="utf-8-sig"))
    pc,types=load_parser(IMPORTER)
    _,model,_=read_model(Path(meta["Model"]).read_bytes(),pc)
    descriptor=points(Path(meta["Entry"]))
    full={42:1,71:1}
    baskets={}
    for connector in model.connectors:
        if connector.name not in descriptor:continue
        name=connector.name
        index=connector.parent if meta["Native"] else next(i for i,n in enumerate(model.nodes) if n.name==("as_refuelling_probe_le_ex.015" if name=="Drogue1" else "as_refuelling_probe_le_ex.031"))
        pose=world(index,model.nodes,types,full)
        center=descriptor[name]
        if meta["Native"]:
            rim=center
        else:
            cloud=[]
            cache={}
            for render in model.render_nodes:
                if not hasattr(render,"parents"):continue
                for vertex in render.vertex_data:
                    parent=render.parents[int(vertex[3])].node
                    cursor=parent
                    while cursor>=0 and cursor!=index:cursor=model.nodes[cursor].parent_idx
                    if cursor!=index:continue
                    if parent not in cache:cache[parent]=world(parent,model.nodes,types,full)
                    cloud.append((cache[parent]@np.array([*vertex[:3],1]))[:3])
            cloud=np.array(cloud)
            if not len(cloud):raise ValueError("No visible basket rim")
            rim=(cloud.min(0)+cloud.max(0))/2
        inverse=np.linalg.inv(pose)
        baskets[name]=(connector,index,inverse@np.r_[rim,1],inverse@np.r_[center,1])
    result=[]
    for line in (folder/"qa9-server.log").read_text(encoding="utf-8",errors="replace").splitlines():
        fields=line.split("|")
        if len(fields)<16 or fields[:1]!=["REFUEL_EVT"] or fields[2]!="7" or fields[3]!="P4 probe pilot":continue
        tip=np.array([float(x) for x in fields[12:15]])
        args={int(a):float(v) for a,v in re.findall(r"(\d+)=(-?[\d.]+)",fields[-1])}
        candidates=[]
        for name,(connector,index,rim_local,center_local) in baskets.items():
            pose=world(index,model.nodes,types,args)
            rim=(pose@rim_local)[:3];center=(pose@center_local)[:3]
            endpoint=world(connector.parent,model.nodes,types,args)[:3,3]
            axis=endpoint-rim;length=float(np.linalg.norm(axis));axis/=length
            delta=tip-rim;depth=float(delta@axis)
            radial=float(np.linalg.norm(delta-depth*axis))
            candidates.append((float(np.linalg.norm(tip-center)),name,center,rim,endpoint,depth,radial,length))
        _,name,center,rim,endpoint,depth,radial,length=min(candidates,key=lambda x:x[0])
        inside=0<=depth<=length
        result.append({"time":float(fields[1]),"basket":name,"receiver":fields[4],"tip":tip.tolist(),"center":center.tolist(),"offset_along_up_right":(tip-center).tolist(),"rim":rim.tolist(),"connector":endpoint.tolist(),"depth_m":depth,"depth_limit_m":length,"radial_m":radial,"inside":inside,"pass":inside and radial<=0.2})
    (folder/"contact-alignment.json").write_text(json.dumps(result,indent=2),encoding="utf-8")
    rows=["CONTACT_ALIGNMENT|time={time:.4f}|basket={basket}|offset={offset}|depth={depth_m:.4f}|limit={depth_limit_m:.4f}|radial={radial_m:.4f}|inside={inside}|pass={pass}".format(**r,offset=",".join(f"{x:.4f}" for x in r["offset_along_up_right"])) for r in result]
    (folder/"contact-alignment.log").write_text("\n".join(rows)+"\n",encoding="utf-8")
    return {"verified":bool(result) and all(r["pass"] for r in result),"events":result}

if __name__=="__main__":print(json.dumps(measure(Path(sys.argv[1])),ensure_ascii=False))
