local env = {}
setfenv(assert(loadfile(assert(arg[1]))),env)()
local receiver
for _, coalition in pairs(env.mission.coalition) do
    for _, country in pairs(coalition.country or {}) do
        for _, category in ipairs({"plane","helicopter"}) do
        for _, group in pairs((country[category] or {}).group or {}) do
            for _, unit in pairs(group.units or {}) do
                if unit.name=="P4 probe pilot" or unit.name=="KC390 REVO Player" then receiver=unit end
            end
        end
        end
    end
end
assert(receiver and receiver.skill=="Player")
if receiver.type=="F-5EM" then
    assert(receiver.payload.pylons[9].CLSID=="{F5EM_PROBEFUEL}", "F5 receiver requires its loadout probe")
elseif receiver.type=="UH-60L" then
    assert(receiver.AddPropAircraft.FuelProbeEnabled==true, "UH60 requires its native probe visibility option")
elseif receiver.type=="Su-30SM" or receiver.type=="Su-35S" then
    for radio=1,2 do
        for channel=1,10 do assert(receiver.Radio[radio].channels[channel]==251, "Flanker radio presets must be initialized") end
    end
end
print("PASS generated " .. receiver.type .. " player payload and mission data")
