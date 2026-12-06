local M = dofile((arg[0]:match("^(.*[\\/])") or "") .. "suites/revo/revo_pilot.lua")
assert(M.fuel_kg(0.35,4900)==1715)
assert(M.fuel_kg(3325,9500,"kg")==3325)
local tanker = {x=0,y=4000,z=0,heading=0,pitch=0,bank=0}
local function receiver(pitch) return {x=-10,y=4000,z=0,heading=0,pitch=pitch,bank=0,speed=150} end
local function new(kd) return M.new({tip={0,0,0},basket={0,0,0},pitch_kd=kd,pitch_ki=0}) end
local baseline, damped = new(0), new(0.6)
for _, pilot in ipairs({baseline,damped}) do pilot.step({own=receiver(0),tanker=tanker,time=0}) end
local a = baseline.step({own=receiver(0.01),tanker=tanker,time=0.1})
local b = damped.step({own=receiver(0.01),tanker=tanker,time=0.1})
assert(b.pitch < a.pitch, "nose-up motion must receive damping")
damped.step({own=receiver(0.01),tanker=tanker,time=1})
assert(damped.pitch_rate == nil, "discard stale pitch rate after a sampling gap")
local recovered = damped.step({own=receiver(0.01),tanker=tanker,time=1.1})
assert(recovered.pitch == 0, "steady pitch must not retain stale damping")
local cascade = M.new({tip={0,0,0},basket={0,0,0},pitch_attitude_kp=4,pitch_ki=0})
local high=receiver(0); high.y=4010
cascade.step({own=high,tanker=tanker,time=0})
local correction=cascade.step({own=high,tanker=tanker,time=0.1})
assert(correction.pitch<0 and cascade.pitch_target<0, "attitude cascade must command descent from above the basket")
local transfer = M.new({tip={0,0,0},basket={0,0,0},stop_at_goal=true,full_share=0.55,fuel_capacity=1000})
transfer.step({own=receiver(0),tanker=tanker,time=0,fuel=400})
transfer.stage, transfer.stage_t = "CONTACT", 0
transfer.step({own=receiver(0),tanker=tanker,time=1,fuel=400,events={contact_count=1}})
assert(transfer.stage=="FILL")
transfer.step({own=receiver(0),tanker=tanker,time=20,fuel=600,events={contact_count=1}})
assert(transfer.stage=="BREAK", "after measured transfer, leave the hose normally")
transfer.step({own=receiver(0),tanker=tanker,time=21,fuel=600,events={contact_count=1,stop_count=1}})
local done=transfer.step({own=receiver(0),tanker=tanker,time=33,fuel=600,events={contact_count=1,stop_count=1}})
assert(done.done and done.done.ok, "native stop during departure must complete the test")
local heli=M.new({tip={0,0,0},basket={0,0,0},helicopter=true,thr_trim=0.3})
local low=receiver(0);low.y=3990
local rise=heli.step({own=low,tanker=tanker,time=0})
assert(rise.throttle>0.3, "helicopter below the basket requires increased collective")
print("PASS player control, fuel units, helicopter collective and transfer departure")
