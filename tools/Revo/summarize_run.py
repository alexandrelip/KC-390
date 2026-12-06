"""Summarize native player refuelling events and measured fuel changes."""
import argparse
import json
import re
from pathlib import Path
from contact_alignment import measure


def summarize(folder):
    path=folder/"qa9-server.log"
    lines=path.read_text(encoding="utf-8",errors="replace").splitlines() if path.exists() else []
    fuel=[];events=[];life=[];doors={a:[] for a in range(900,905)}
    for line in lines:
        fields=line.split("|")
        if len(fields)>3 and fields[0]=="GEO" and fields[2]=="P4 probe pilot":
            value=re.search(r"fuel=([\d.]+)",line)
            if value:fuel.append((float(fields[1]),float(value.group(1))))
        elif len(fields)>4 and fields[0]=="REFUEL_EVT" and fields[3]=="P4 probe pilot":
            events.append((float(fields[1]),int(fields[2])))
        if fields[0] in ("TK","TANKER_ALL_ARGS"):
            value=re.search(r"life=([\d.]+)",line)
            if value:life.append(float(value.group(1)))
            for arg in doors:
                doors[arg].extend(float(v) for v in re.findall(r"(?<!\d)"+str(arg)+r"=(-?[\d.]+)",line))
    contact=None;longest=0;contacts=0
    for time,event in events:
        if event==7:contact=time;contacts+=1
        elif event==14 and contact is not None:longest=max(longest,time-contact);contact=None
    if contact is not None and fuel:longest=max(longest,fuel[-1][0]-contact)
    starts=[t for t,event in events if event==7]
    contact_fuel=[f for t,f in fuel if not starts or t>=starts[0]-1]
    gain=0; floor=contact_fuel[0] if contact_fuel else 0
    if starts:
        for value in contact_fuel:
            floor=min(floor,value);gain=max(gain,value-floor)
    jsonl=folder/"p4-probe.jsonl"
    rows=[json.loads(l) for l in jsonl.read_text(encoding="utf-8").splitlines()] if jsonl.exists() else []
    cameras=[r["camera_distance"] for r in rows if r.get("kind")=="CK" and "camera_distance" in r]
    summary=next((r for r in reversed(rows) if r.get("kind")=="SUMMARY"),{})
    alignment=measure(folder)
    fuel_verified=contacts>0 and longest>=15 and gain>=0.02
    return {"run":str(folder),"contacts":contacts,"longest_s":round(longest,2),"fuel_gain_fraction":round(gain,5),
            "fuel_start":fuel[0][1] if fuel else None,"fuel_end":fuel[-1][1] if fuel else None,
            "tanker_life_min":min(life) if life else None,"cockpit_distance_min":min(cameras) if cameras else None,
            "door_peaks":{str(a):max(abs(v) for v in values) if values else None for a,values in doors.items()},
            "pilot":summary.get("pilot"),"fuel_transfer_verified":fuel_verified,"contact_alignment_verified":alignment["verified"],"transfer_verified":fuel_verified and alignment["verified"]}


def main():
    parser=argparse.ArgumentParser();parser.add_argument("folder",type=Path);args=parser.parse_args()
    result=summarize(args.folder)
    (args.folder/"revo-result.json").write_text(json.dumps(result,ensure_ascii=False,indent=2),encoding="utf-8")
    print(json.dumps(result,ensure_ascii=False))


if __name__=="__main__":main()
