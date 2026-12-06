-- QA9 functional harness: stages the reference AMX_Free_Flight mission for one player AMX_M, with every option read from a Lua options file.
-- Runs under the DCS luae.exe (Lua 5.1). usage: luae.exe make_mission.lua <staging dir holding the extracted mission> <options.lua>
-- Fork of Harness-Air/make_start_mission.lua (not edited): same unit/weather handling; the options file adds the start position / heading override,
-- the payload (pylons, gun, chaff, flare), the weather (temperature, QNH, cloud preset + precipitation, fog, wind) and the start date / time.
local template, options_path = arg[1], arg[2]
assert(template and options_path, "usage: make_mission.lua <stage> <options.lua>")
template = template:gsub("\\", "/")
local opts = assert(loadfile(options_path))()
local start = assert(opts.start, "start required")
assert(start == "hot" or start == "cold" or start == "air", "start must be hot, cold or air")
local fuel_kg = assert(tonumber(opts.fuel), "fuel required")

local function read(path, key)
    local env = {}; local result = setfenv(assert(loadfile(path)), env)()
    return key and assert(env[key]) or result
end
local function literal(value)
    if type(value) == "string" then return string.format("%q", value) end
    if type(value) == "number" then assert(value == value and math.abs(value) < math.huge); return string.format("%.17g", value) end
    if type(value) == "boolean" then return tostring(value) end
    assert(type(value) == "table", "Plain data only")
    local keys, out = {}, {"{\n"}; for k in pairs(value) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) if type(a) ~= type(b) then return type(a) < type(b) end return a < b end)
    for _, key in ipairs(keys) do out[#out + 1] = "[" .. literal(key) .. "]=" .. literal(value[key]) .. ",\n" end
    return table.concat(out) .. "}"
end
local function write_text(path, text)
    local f = assert(io.open(path, "wb")); assert(f:write(text)); assert(f:close())
end

local mission = read(template .. "/mission", "mission")
assert(mission.theatre == "Caucasus")
local selected, owner
for _, side in pairs(mission.coalition) do
    if type(side) == "table" then
        for _, country in ipairs(side.country or {}) do
            for _, group in ipairs(country.plane and country.plane.group or {}) do
                for _, unit in ipairs(group.units or {}) do
                    if not selected and unit.type == "AMX" and unit.skill == "Client" then
                        selected, owner = group, country
                        group.units = {unit}
                        unit.type = opts.player_type or "AMX_M"; unit.skill = "Player"; unit.name = "P4 probe pilot"
                        if unit.type ~= "AMX_M" then unit.Radio, unit.AddPropAircraft = opts.radio, opts.properties end
                        local payload = opts.payload or {}
                        local pylons = {}
                        for key, value in pairs(payload.pylons or {}) do pylons[tonumber(key) or key] = value end   -- JSON keys are strings; DCS wants station numbers
                        unit.payload = {pylons = pylons, fuel = fuel_kg, gun = payload.gun or 100, chaff = payload.chaff or 0, flare = payload.flare or 0}
                        unit.livery_id = opts.livery; unit.speed = 0
                        group.name = "P4 probe"; group.uncontrolled = false; group.lateActivation = false; group.start_time = 0
                        local point = assert(group.route.points[1])
                        assert(point.action == "From Parking Area Hot", "Reference start must be the hot parking start")
                        if start == "cold" then
                            point.action = "From Parking Area"; point.type = "TakeOffParking"
                        end
                        point.speed = 0; point.task = {id = "ComboTask", params = {tasks = {}}}
                        if opts.x and opts.y then unit.x, unit.y, point.x, point.y = opts.x, opts.y, opts.x, opts.y end
                        if opts.heading_deg then unit.heading = math.rad(opts.heading_deg) end
                        if start == "air" then
                            local air_alt, air_speed = assert(tonumber(opts.air_alt)), assert(tonumber(opts.air_speed))
                            unit.parking, unit.parking_id = nil, nil
                            unit.alt, point.alt = air_alt, air_alt
                            unit.alt_type, point.alt_type = "BARO", "BARO"
                            unit.speed, point.speed = air_speed, air_speed
                            point.action, point.type, point.airdromeId = "Turning Point", "Turning Point", nil
                            point.ETA, point.ETA_locked, point.speed_locked, point.formation_template = 0, true, true, ""
                        end
                        group.route.points = {point}
                    end
                end
            end
            for _, category in ipairs({"plane", "helicopter", "vehicle", "ship", "static"}) do
                if country[category] then country[category].group = {} end
            end
        end
    end
end
assert(selected and owner, "Reference AMX player unit not found")
if opts.player_category=="helicopter" then owner.helicopter={group={selected}};owner.plane.group={} else owner.plane.group={selected} end
mission.trig = {actions = {}, conditions = {}, func = {}, funcStartup = {}, flag = {}, custom = {}, customStartup = {}, events = {}}
mission.trigrules = {}; mission.triggers = {zones = {}}

local weather = opts.weather or {}
mission.weather = mission.weather or {}
mission.weather.atmosphere_type = 0
mission.weather.season = mission.weather.season or {}
mission.weather.season.temperature = weather.temperature or 15
mission.weather.qnh = weather.qnh or 760
mission.weather.groundTurbulence = weather.ground_turbulence or 0
local clouds = weather.clouds or {}
mission.weather.clouds = {base = clouds.base or 5000, thickness = clouds.thickness or 200, density = clouds.density or 0, iprecptns = clouds.iprecptns or 0}
if clouds.preset then mission.weather.clouds.preset = clouds.preset end
local wind = weather.wind or {ground = 0, at2000 = 0, at8000 = 0}
mission.weather.wind = {atGround = {speed = wind.ground or 0, dir = wind.dir or 0}, at2000 = {speed = wind.at2000 or 0, dir = wind.dir or 0},
    at8000 = {speed = wind.at8000 or 0, dir = wind.dir or 0}}
mission.weather.enable_fog = weather.fog and true or false
if weather.fog then mission.weather.fog = {thickness = weather.fog.thickness or 200, visibility = weather.fog.visibility or 800} end
mission.weather.enable_dust = false
mission.weather.dust_density = 0
if weather.visibility then mission.weather.visibility = {distance = weather.visibility} end
if opts.start_time then mission.start_time = opts.start_time end
if opts.date then mission.date = opts.date end
mission.forcedOptions = {fuel = false, weapons = false, easyCommunication = true}
local source = "mission = " .. literal(mission) .. "\n"
assert(loadstring(source))
write_text(template .. "/mission", source)
print("P4_START_MISSION_OK|" .. start)
