local source, destination, receiver = assert(arg[1]), assert(arg[2]), assert(arg[3])
local settings = {
 ["F-5EM"]={tip={4.980,0.890,0.805},fuel=650,pylons={[9]={CLSID="{F5EM_PROBEFUEL}"}}},
 ["A-4E-C"]={tip={6.966,-0.366,0.486},fuel=740},
 ["FA-18C_hornet"]={tip={6.731,0.825,0.492},fuel=1470},
 ["UH-60L"]={tip={10.586,-1.568,1.325},fuel=408,helicopter=true},
}
local rx=assert(settings[receiver]);local env={};setfenv(assert(loadfile(source)),env)();local mission=env.mission
local tankerGroup, playerGroup, owner
for _,coalition in pairs(mission.coalition) do
 for _,country in pairs(coalition.country or {}) do
  for _,group in pairs((country.plane or {}).group or {}) do
   if group.units[1].type=="KC-390" then tankerGroup=group else playerGroup=group;owner=country end
  end
 end
end
assert(tankerGroup and playerGroup and owner)
local alt=rx.helicopter and 1000 or 2000;local speed=rx.helicopter and 70 or 150
local pitch=rx.helicopter and 0.15 or 0.087;local x,y=-293639.70034572,640869.69086517
local function point(px,py,palt,first,tanker)
 return {x=px,y=py,alt=palt,alt_type="BARO",speed=speed,speed_locked=true,ETA=0,ETA_locked=first,action="Turning Point",type="Turning Point",task={id="ComboTask",params={tasks=tanker and first and {{id="Tanker",enabled=true,auto=true,number=1,params={}}} or {}}}}
end
local t=tankerGroup.units[1];t.x,t.y,t.alt,t.speed,t.heading,t.psi=x,y,alt,speed,0,0
t.name="KC390 Texaco 1-1";tankerGroup.name="KC390 Tanker";tankerGroup.x,tankerGroup.y=x,y
t.payload.fuel=rx.helicopter and 10000 or 20000;tankerGroup.radioSet=true;tankerGroup.communication=true;tankerGroup.frequency=251;tankerGroup.modulation=0;tankerGroup.task="Refueling"
t.callsign={1,1,1,name="Texaco11"};tankerGroup.route.points={point(x,y,alt,true,true),point(x+100000,y,alt,false,true)}
local bx=-31.000-80;local by=-7.113588;local bz=-14.044853
local px=x+bx*math.cos(pitch)-by*math.sin(pitch)-rx.tip[1]
local py=y+bz-rx.tip[3];local palt=alt+bx*math.sin(pitch)+by*math.cos(pitch)-rx.tip[2]
local u=playerGroup.units[1];u.type,u.skill,u.name=receiver,"Player","KC390 REVO Player"
u.x,u.y,u.alt,u.speed,u.heading,u.psi=px,py,palt,speed,0,0;u.alt_type="BARO";u.livery_id=nil;u.Radio=nil;u.AddPropAircraft=rx.helicopter and {FuelProbeEnabled=true} or nil;u.parking,u.parking_id=nil,nil
u.payload={fuel=rx.fuel,pylons=rx.pylons or {},gun=100,flare=30,chaff=30}
u.callsign={2,1,1,name="Enfield11"};playerGroup.name="KC390 Receiver "..receiver;playerGroup.x,playerGroup.y=px,py;playerGroup.frequency=251;playerGroup.radioSet=true;playerGroup.communication=true;playerGroup.task=rx.helicopter and "Transport" or "CAP";playerGroup.route.points={point(px,py,palt,true,false),point(px+90000,py,palt,false,false)}
owner.plane.group={tankerGroup};if rx.helicopter then owner.helicopter={group={playerGroup}} else owner.plane.group[2]=playerGroup end
mission.requiredModules={["KC-390"]="KC-390"};mission.forcedOptions={easyCommunication=true,easyFlight=false,immortal=false};mission.start_time=8*3600
mission.descriptionText="KC-390 REVO / "..receiver..". Player airborne, low fuel, behind LEFT basket. Texaco11 / 251 MHz AM. Extend the probe, request rejoin then ready pre-contact. Tanker "..math.floor(speed*1.943844).." kt / "..alt.." m. Cargo ramp locked closed."
mission.trig={actions={},conditions={},func={},funcStartup={},flag={},custom={},customStartup={},events={}};mission.trigrules={};mission.triggers={zones={}}
local function literal(v)
 if type(v)=="table" then local out={"{"};for k,val in pairs(v) do out[#out+1]="["..literal(k).."]="..literal(val).."," end;return table.concat(out).."}" end
 if type(v)=="string" then return string.format("%q",v) end
 return tostring(v)
end
local f=assert(io.open(destination,"wb"));f:write("mission="..literal(mission));f:close()
print("READY_REVO|"..receiver.."|fuel="..rx.fuel.."|speed="..speed.."|alt="..alt)
