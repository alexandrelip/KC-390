local stage=assert(arg[1])
local environment={}
setfenv(assert(loadfile(stage.."/mission")),environment)()
local mission=assert(environment.mission)
local player,tanker=0,0
for _,side in pairs(mission.coalition) do
    for _,country in pairs(side.country or {}) do
        for _,group in pairs((country.plane or {}).group or {}) do
            for _,unit in ipairs(group.units or {}) do
                if unit.type=="KC130" then
                    unit.type="KC-390";unit.name="R3 Tanker";group.name="R3 Tanker Group";tanker=tanker+1
                elseif unit.type=="A-4E-C" and unit.skill=="Player" then
                    unit.name="P4 probe pilot";player=player+1
                end
            end
        end
    end
end
assert(player==1 and tanker==1,"Expected one A-4 player and native tanker")
local function literal(value)
    if type(value)=="string" then return string.format("%q",value) end
    if type(value)=="number" then return string.format("%.17g",value) end
    if type(value)=="boolean" then return tostring(value) end
    assert(type(value)=="table")
    local result={"{"}
    for key,item in pairs(value) do result[#result+1]="["..literal(key).."]="..literal(item).."," end
    return table.concat(result).."}"
end
local file=assert(io.open(stage.."/mission","wb"));file:write("mission="..literal(mission));file:close()
print("P4_START_MISSION_OK|native A-4 reference; tanker type replaced; original flight data retained")
