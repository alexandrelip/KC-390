local work = assert(arg[1])
local profile = assert(arg[2])
local scenario = arg[3] or "Damage"
local rendered = arg[4] == "Render"
local wingSide = arg[5] == "Right" and 1 or -1
local missileSystem = arg[6] or "Tor"
local liveryOverride = arg[7] and arg[7] ~= "" and arg[7] or nil
local observeSeconds = tonumber(arg[10]) or 0
local captureTanker = arg[11] == "1"
local originalMission = arg[12] == "1"
local captureReceiver = arg[13] == "1"
local receiverType = arg[8] and arg[8] ~= "" and arg[8] or "FA-18C_hornet"
local tankerType = arg[9] and arg[9] ~= "" and arg[9] or "KC-390"
local TANKER_BASKETS = {
    ["KC-390"] = { left = { -31.000, -7.113588, -14.044853 }, right = { -31.000, -7.113590, 13.951383 } },
    KC130 = { left = { -28.338, -3.153, -13.884 }, right = { -28.338, -3.153, 13.913 } },
    KC135MPRS = { left = { -34.535, -4.026, -18.837 }, right = { -34.535, -4.026, 18.806 } },
}
local scriptRoot = (arg[0]:gsub("\\", "/")):match("^(.*)/")
local cameraTarget
local function serialize(value)
    if type(value) == "table" then
        local fields = {}
        for key, item in pairs(value) do fields[#fields + 1] = "[" .. serialize(key) .. "]=" .. serialize(item) end
        return "{" .. table.concat(fields, ",") .. "}"
    elseif type(value) == "string" then
        return string.format("%q", value)
    elseif type(value) == "number" or type(value) == "boolean" then
        return tostring(value)
    end
    error("Unsupported serialized type: " .. type(value))
end
local function write(path, text)
    assert(loadstring(text), path)
    local file = assert(io.open(path, "wb"))
    assert(file:write(text))
    assert(file:close())
end
assert(loadfile(work .. "/staged/mission"))()
local prototype, prototypeGroup
for _, coalitionData in pairs(mission.coalition) do
    for _, countryData in pairs(coalitionData.country or {}) do
        for _, groupData in pairs((countryData.plane or {}).group or {}) do
            for _, unitData in ipairs(groupData.units or {}) do
                if unitData.type == "KC-390" then prototype, prototypeGroup = unitData, groupData end
            end
        end
    end
end
assert(prototype, "Source mission has no KC-390")
local function makeGroup(typeName, name, identifier, offset)
    local unit = assert(loadstring("return " .. serialize(prototype)))()
    unit.type, unit.name, unit.unitId = typeName, name, identifier
    unit.skill, unit.alt, unit.alt_type = "Excellent", 6000, "BARO"
    unit.x, unit.y = prototype.x, prototype.y + offset
    unit.heading, unit.psi, unit.speed = 0, 0, 170
    unit.parking, unit.parking_id, unit.livery_id = nil, nil, nil
    unit.payload = { fuel = 10000, flare = 60, chaff = 60, gun = 0, pylons = {} }
    local points = {}
    for index = 1, 2 do
        points[index] = {
            type = "Turning Point", action = "Turning Point", alt = 6000,
            alt_type = "BARO", x = unit.x + (index - 1) * 60000, y = unit.y,
            speed = 170, speed_locked = true, ETA = 0, ETA_locked = index == 1,
            task = { id = "ComboTask", params = { tasks = {} } },
        }
    end
    return {
        name = name .. "_GROUP", groupId = identifier, units = { unit },
        x = unit.x, y = unit.y, task = "Transport", start_time = 0,
        lateActivation = false, uncontrolled = false, communication = false,
        route = { points = points },
    }
end
if scenario == "Missile" then
    for _, coalitionData in pairs(mission.coalition) do coalitionData.country = {} end
    -- Batumi runway coordinates from the existing takeoff template are not
    -- required: runtime resolves the native Airbase position for the launcher.
    local group = makeGroup("KC-390", "MISSILE_KC390", 101, 0)
    local control = makeGroup("KC-390", "CONTROL_KC390", 103, 40000)
    -- Batumi parking reference verified in KC-390 Takeoff Test.miz (airbase 22).
    assert(mission.theatre == "Caucasus", "Missile scenario requires Caucasus")
    for _, aircraftGroup in ipairs({ group, control }) do
        local unit = aircraftGroup.units[1]
        local offset = aircraftGroup == control and 40000 or 0
        unit.x, unit.y, unit.alt, unit.speed = -355990.9375 - 6500, 618136.9375 + offset, 1000, 140
        unit.payload.flare, unit.payload.chaff = 0, 0
        unit.livery_id = "FAB Standard"
        aircraftGroup.x, aircraftGroup.y = unit.x, unit.y
        for index, point in ipairs(aircraftGroup.route.points) do
            point.x, point.y, point.alt, point.speed = unit.x + (index - 1) * 60000, unit.y, unit.alt, unit.speed
        end
    end
    cameraTarget = group.units[1]
    mission.coalition.blue.country = { { id = 2, name = "USA", plane = { group = { group, control } } } }
    mission.start_time = 43200
    for _, wind in pairs(mission.weather.wind) do wind.speed = 0 end
elseif scenario == "Wings" then
    for _, coalitionData in pairs(mission.coalition) do coalitionData.country = {} end
    local group = makeGroup("KC-390", "WING_KC390", 101, 0)
    group.units[1].alt = 1500
    for _, point in ipairs(group.route.points) do point.alt = 1500 end
    mission.coalition.blue.country = { { id = 2, name = "USA", plane = { group = { group } } } }
    mission.start_time = 43200
    for _, wind in pairs(mission.weather.wind) do wind.speed = 0 end
elseif scenario == "Views" then
    local parked = assert(loadstring("return " .. serialize(prototypeGroup)))()
    parked.name, parked.groupId, parked.uncontrolled = "VIEWS_GROUP", 201, true
    parked.units = { assert(loadstring("return " .. serialize(prototype)))() }
    parked.units[1].name, parked.units[1].unitId = "VIEWS_KC390", 201
    if liveryOverride then parked.units[1].livery_id = liveryOverride end
    assert(parked.route.points[1].type == "TakeOffParking", "Views test requires a cold parking mission")
    for _, coalitionData in pairs(mission.coalition) do coalitionData.country = {} end
    mission.coalition.blue.country = { { id = 2, name = "USA", plane = { group = { parked } } } }
    for _, wind in pairs(mission.weather.wind) do wind.speed = 0 end
elseif scenario == "ViewsAir" then
    for _, coalitionData in pairs(mission.coalition) do coalitionData.country = {} end
    local group = makeGroup("KC-390", "VIEWS_KC390", 101, 0)
    group.units[1].alt, group.units[1].speed = 1500, 150
    if liveryOverride then group.units[1].livery_id = liveryOverride end
    for _, point in ipairs(group.route.points) do point.alt, point.speed = 1500, 150 end
    mission.coalition.blue.country = { { id = 2, name = "USA", plane = { group = { group } } } }
    mission.start_time = 43200
    for _, wind in pairs(mission.weather.wind) do wind.speed = 0 end
elseif scenario == "Turns" then
    for _, coalitionData in pairs(mission.coalition) do coalitionData.country = {} end
    local group = makeGroup("KC-390", "TURNS_KC390", 101, 0)
    local unit = group.units[1]
    unit.alt, unit.speed = 1800, 150
    -- A square of 12 km sides: four 90 degree turns and a closing leg.
    local corners = { { 0, 0 }, { 0, 12000 }, { 12000, 12000 }, { 12000, 0 }, { 0, 0 }, { 0, 12000 } }
    group.route.points = {}
    for index, corner in ipairs(corners) do
        group.route.points[index] = {
            type = "Turning Point", action = "Turning Point", alt = 1800, alt_type = "BARO",
            x = unit.x + corner[1], y = unit.y + corner[2], speed = 150, speed_locked = true,
            task = { id = "ComboTask", params = { tasks = {} } },
        }
    end
    mission.coalition.blue.country = { { id = 2, name = "USA", plane = { group = { group } } } }
    mission.start_time = 43200
    for _, wind in pairs(mission.weather.wind) do wind.speed = 0 end
elseif scenario == "Glass" then
    local parked = assert(loadstring("return " .. serialize(prototypeGroup)))()
    parked.name, parked.groupId, parked.uncontrolled = "GLASS_COLD_GROUP", 201, true
    parked.units = { assert(loadstring("return " .. serialize(prototype)))() }
    parked.units[1].name, parked.units[1].unitId = "GLASS_KC390", 201
    if liveryOverride then parked.units[1].livery_id = liveryOverride end
    assert(parked.route.points[1].type == "TakeOffParking", "Glass test requires a cold parking mission")
    for _, coalitionData in pairs(mission.coalition) do coalitionData.country = {} end
    mission.coalition.blue.country = { { id = 2, name = "USA", plane = { group = { parked } } } }
    for _, wind in pairs(mission.weather.wind) do wind.speed = 0 end
elseif scenario == "Damage" then
    for _, coalitionData in pairs(mission.coalition) do coalitionData.country = {} end
    mission.coalition.blue.country = {
        { id = 2, name = "USA", plane = { group = {
            makeGroup("KC-390", "HP_KC390", 101, 0),
            makeGroup("C-130", "HP_C130", 102, 2000),
            makeGroup("KC-390", "AI_KC390", 103, 4000),
        } } },
    }
elseif scenario == "Landing" then
    local group = makeGroup("KC-390", "LANDING_KC390", 101, 0)
    local unit = group.units[1]
    unit.x, unit.y, unit.alt, unit.speed = -344990.9375, 603136.9375, 900, 95
    unit.heading = math.atan2(15000, -11000)
    unit.psi = -unit.heading
    unit.livery_id = liveryOverride or "FAB Standard"
    group.x, group.y = unit.x, unit.y
    group.route.points = {
        { type = "Turning Point", action = "Turning Point", x = unit.x, y = unit.y,
          alt = unit.alt, alt_type = "BARO", speed = unit.speed, speed_locked = true,
          task = { id = "ComboTask", params = { tasks = {} } } },
        { type = "Land", action = "Landing", x = -355990.9375, y = 618136.9375,
          alt = 10, alt_type = "BARO", speed = 64, airdromeId = 22,
          task = { id = "ComboTask", params = { tasks = {} } } },
    }
    for _, coalitionData in pairs(mission.coalition) do coalitionData.country = {} end
    mission.coalition.blue.country = { { id = 2, name = "USA", plane = { group = { group } } } }
    mission.start_time = 43200
    for _, wind in pairs(mission.weather.wind) do wind.speed = 0 end
elseif scenario == "Fans" then
    local parked = assert(loadstring("return " .. serialize(prototypeGroup)))()
    parked.name, parked.groupId, parked.uncontrolled = "FAN_COLD_GROUP", 201, true
    parked.units = { assert(loadstring("return " .. serialize(prototype)))() }
    parked.units[1].name, parked.units[1].unitId = "FAN_COLD", 201
    assert(parked.route.points[1].type == "TakeOffParking", "Fans test requires a cold parking mission")
    for _, coalitionData in pairs(mission.coalition) do coalitionData.country = {} end
    mission.coalition.blue.country = {
        { id = 2, name = "USA", plane = { group = {
            parked, makeGroup("KC-390", "FAN_RUNNING", 202, 4000),
            makeGroup("KC-135", "FAN_NATIVE", 203, 8000),
        } } },
    }
    for _, wind in pairs(mission.weather.wind) do wind.speed = 0 end
elseif scenario == "Revo" and not originalMission then
    -- The shipped REVO mission uses the F-5EM mod as receiver; the receiver under test replaces it in the temporary copy only.
    local fuelByReceiver = { ["FA-18C_hornet"] = 2000, AMX_M = 800, ["F-5EM"] = 700, ["Su-30SM"] = 3000, ["Su-33"] = 3000, ["Su-35S"] = 3000, ["A-4E-C"] = 600, ["JF-17"] = 700 }
    assert(fuelByReceiver[receiverType], "Unknown receiver " .. tostring(receiverType))
    for _, coalitionData in pairs(mission.coalition) do
        for _, countryData in pairs(coalitionData.country or {}) do
            for _, groupData in pairs((countryData.plane or {}).group or {}) do
                for _, unitData in ipairs(groupData.units or {}) do
                    if unitData.type == "KC-390" then
                        unitData.type = tankerType
                        unitData.livery_id = (tankerType == "KC-390") and unitData.livery_id or nil
                    end
                    if unitData.type ~= tankerType then
                        unitData.type, unitData.livery_id, unitData.AddPropAircraft, unitData.Radio = receiverType, nil, nil, nil
                        unitData.payload = { fuel = fuelByReceiver[receiverType], flare = 60, chaff = 60, gun = 100, pylons = receiverType == "F-5EM" and {[9] = {CLSID = "{F5EM_PROBEFUEL}"}} or {} }
                    end
                end
            end
        end
    end
elseif scenario == "Doors" then
    local function parkedGroup(typeName, name, identifier, spot)
        local group = assert(loadstring("return " .. serialize(prototypeGroup)))()
        group.name, group.groupId, group.uncontrolled = name .. "_GROUP", identifier, true
        group.units = { assert(loadstring("return " .. serialize(prototype)))() }
        local unit = group.units[1]
        unit.type, unit.name, unit.unitId = typeName, name, identifier
        if typeName ~= "KC-390" then unit.livery_id = nil end
        if spot then
            unit.parking, unit.parking_id = tostring(spot), nil
            group.route.points[1].parking, group.route.points[1].parking_id = tostring(spot), nil
        end
        assert(group.route.points[1].type == "TakeOffParking", "Doors test requires a cold parking mission")
        return group
    end
    for _, coalitionData in pairs(mission.coalition) do coalitionData.country = {} end
    mission.coalition.blue.country = {
        { id = 2, name = "USA", plane = { group = {
            parkedGroup("KC-390", "DOORS_GROUND_KC390", 301, nil),
            parkedGroup("KC130", "DOORS_GROUND_KC130", 302, 7),
            parkedGroup("C-130", "DOORS_GROUND_C130", 303, 11),
            makeGroup("KC-390", "DOORS_AIR_KC390", 304, 0),
            makeGroup("KC130", "DOORS_AIR_KC130", 305, 3000),
            makeGroup("C-130", "DOORS_AIR_C130", 306, 6000),
        } } },
    }
    for _, wind in pairs(mission.weather.wind) do wind.speed = 0 end
end
mission.requiredModules = { ["KC-390"] = "KC-390" }
mission.forcedOptions = { immortal = false, easyFlight = false, birds = 0 }
local runtime = [=[
if KC390_AI_RUNNING then return end
KC390_AI_RUNNING = true
env.info("KC390_AI_START")
local blast_pass = false
local hits = 0
local visual_damage, visual_peak = {}, 0
local flight = assert(Unit.getByName("AI_KC390"))
local flight_start, fuel_start = flight:getPoint(), flight:getFuel()
local function life(name)
    local unit = Unit.getByName(name)
    return unit and unit:isExist() and unit:getLife() or 0
end
timer.scheduleFunction(function(_, currentTime)
    for _, name in ipairs({ "HP_KC390", "GUN_KC390" }) do
        local unit = Unit.getByName(name)
        if unit and unit:isExist() then
            for argument = 140, 179 do
                local value = unit:getDrawArgumentValue(argument)
                if value and value > (visual_damage[name .. argument] or 0) + 0.0001 then
                    visual_damage[name .. argument] = value
                    visual_peak = math.max(visual_peak, value)
                    env.info(string.format("KC390_AI_DAMAGE_ARG name=%s arg=%d value=%.6f", name, argument, value))
                end
            end
        end
    end
    if currentTime < 70 then return currentTime + 0.1 end
end, nil, timer.getTime() + 0.1)
world.addEventHandler({ onEvent = function(_, event)
    if event.id == world.event.S_EVENT_HIT and event.target then
        local valid, name = pcall(event.target.getName, event.target)
        if valid and name == "GUN_KC390" then
            hits = hits + 1
            if hits <= 5 then env.info("KC390_AI_GUN_HIT count=" .. hits) end
        end
    end
end })
local base = assert(Airbase.getByName("Batumi")):getPoint()
local altitude = land.getHeight({ x = base.x, y = base.z }) + 250
local points = {}
for index = 1, 2 do
    points[index] = {
        type = "Turning Point", action = "Turning Point", alt = altitude, alt_type = "BARO",
        x = base.x - 2000 + (index - 1) * 20000, y = base.z,
        speed = 110, speed_locked = true, ETA = 0, ETA_locked = index == 1,
        task = { id = "ComboTask", params = { tasks = {} } },
    }
end
local target = assert(coalition.addGroup(country.id.USA, Group.Category.AIRPLANE, {
    name = "GUN_KC390_GROUP", groupId = 501, task = "Transport", start_time = 0,
    x = points[1].x, y = points[1].y, route = { points = points },
    units = { {
        name = "GUN_KC390", unitId = 501, type = "KC-390", skill = "Excellent",
        x = points[1].x, y = points[1].y, alt = altitude, alt_type = "BARO",
        speed = 110, heading = 0, psi = 0, onboard_num = "501",
        payload = { fuel = 8000, flare = 60, chaff = 60, gun = 0, pylons = {} },
    } },
}))
target:getController():setOption(AI.Option.Air.id.REACTION_ON_THREAT, AI.Option.Air.val.REACTION_ON_THREAT.NO_REACTION)
local guns = {}
for index = 1, 2 do
    local group = assert(coalition.addGroup(country.id.RUSSIA, Group.Category.GROUND, {
        name = "HP_GUN_GROUP_" .. index, groupId = 600 + index, task = "Ground Nothing",
        units = { {
            name = "HP_GUN_" .. index, unitId = 600 + index, type = "Vulcan", skill = "Excellent",
            x = base.x + (index - 1) * 1400, y = base.z + 120, heading = 0,
        } },
    }))
    group:getController():setOption(AI.Option.Ground.id.ALARM_STATE, AI.Option.Ground.val.ALARM_STATE.RED)
    group:getController():setOption(AI.Option.Ground.id.ROE, AI.Option.Ground.val.ROE.OPEN_FIRE)
    guns[index] = group:getUnit(1)
end
local function ammunition()
    local total = 0
    for _, gun in ipairs(guns) do
        for _, item in ipairs(gun:getAmmo() or {}) do total = total + item.count end
    end
    return total
end
local ammo_start = ammunition()
env.info(string.format("KC390_AI_GUN_START life=%.3f ammo=%d altitude=%.1f", life("GUN_KC390"), ammo_start, altitude))
local names, baseline = { "HP_KC390", "HP_C130" }, {}
local powers, stage = { 1, 5, 25, 100 }, 0
timer.scheduleFunction(function(_, currentTime)
    local ok, failure = pcall(function()
        for _, name in ipairs(names) do
            if stage == 0 then
                baseline[name] = life(name)
                assert(baseline[name] == (name == "HP_C130" and 45 or 20), name .. " initial HP")
            end
            env.info(string.format("KC390_AI_HP stage=%d name=%s life=%.6f initial=%.6f", stage, name, life(name), baseline[name]))
        end
        if stage == #powers then
            blast_pass = life("HP_KC390") <= 1 and life("HP_C130") <= 1
            env.info("KC390_AI_BLAST " .. (blast_pass and "PASS" or "FAIL"))
        else
            for _, name in ipairs(names) do
                local unit = Unit.getByName(name)
                if unit and unit:isExist() and unit:getLife() > 1 then
                    local point = unit:getPoint()
                    point.y = point.y + 0.5
                    trigger.action.explosion(point, powers[stage + 1])
                end
            end
        end
    end)
    if not ok then env.error("KC390_AI_RESULT ERROR " .. tostring(failure)); return end
    stage = stage + 1
    if stage <= #powers then return currentTime + 4 end
end, nil, timer.getTime() + 3)
timer.scheduleFunction(function()
    local ok, failure = pcall(function()
        assert(flight:isExist(), "Navigation control aircraft disappeared")
        local current = flight:getPoint()
        local distance = math.sqrt((current.x - flight_start.x)^2 + (current.z - flight_start.z)^2)
        local navigation = flight:inAir() and flight:getLife() == 20 and distance > 3000 and flight:getFuel() < fuel_start
        local gun_pass = hits > 0 and life("GUN_KC390") < 20 and ammunition() < ammo_start
        for argument = 140, 179 do
            assert(flight:getDrawArgumentValue(argument) == 0, "Undamaged aircraft has a damage argument: " .. argument)
        end
        local visual_pass = not require_visual_damage or visual_peak > 0
        env.info(string.format("KC390_AI_FLIGHT distance=%.1f life=%.3f fuel_start=%.6f fuel_end=%.6f result=%s", distance, flight:getLife(), fuel_start, flight:getFuel(), navigation and "PASS" or "FAIL"))
        env.info(string.format("KC390_AI_GUN hits=%d life=%.3f ammo_start=%d ammo_end=%d result=%s", hits, life("GUN_KC390"), ammo_start, ammunition(), gun_pass and "PASS" or "FAIL"))
        env.info(string.format("KC390_AI_VISUAL_ARGUMENTS required=%s peak=%.6f result=%s", tostring(require_visual_damage), visual_peak, visual_pass and "PASS" or "FAIL"))
        env.info("KC390_AI_RESULT " .. (blast_pass and navigation and gun_pass and visual_pass and "PASS" or "FAIL"))
        trigger.action.setUserFlag("KC390_AI_DONE", 1)
    end)
    if not ok then env.error("KC390_AI_RESULT ERROR " .. tostring(failure)) end
end, nil, timer.getTime() + 65)
]=]
if scenario == "Missile" then
    local file = assert(io.open(scriptRoot .. "/missile_damage_test.lua", "rb"))
    runtime = "local KC390_TEST_MISSILE = " .. string.format("%q", missileSystem) .. "\n" .. assert(file:read("*a"))
    file:close()
elseif scenario == "Wings" then
    runtime = "local side = " .. wingSide .. "\n" .. [=[
if KC390_AI_RUNNING then return end
KC390_AI_RUNNING = true
local started, stage, sample = timer.getTime(), 1, 0
local unit = assert(Unit.getByName("WING_KC390"))
local blasts = { {12, 1}, {20, 5}, {28, 25}, {36, 100} }
local arguments = { 150, 151, 154, 155, 156, 157, 158, 159, 160, 161, 162, 163, 164, 165 }
env.info("KC390_AI_START wings side=" .. side .. " id=" .. unit:getID())
timer.scheduleFunction(function(_, currentTime)
    local ok, failure = pcall(function()
        local elapsed = currentTime - started
        sample = sample + 1
        if sample % 10 == 1 and unit:isExist() then
            local values = {}
            for _, argument in ipairs(arguments) do
                local valid, value = pcall(unit.getDrawArgumentValue, unit, argument)
                values[#values + 1] = argument .. "=" .. (valid and tostring(value) or "unavailable")
            end
            local valid, life = pcall(unit.getLife, unit)
            env.info(string.format("KC390_AI_WING_STATE time=%.2f exists=%s life=%s args=%s", elapsed, tostring(unit:isExist()), valid and tostring(life) or "unavailable", table.concat(values, ",")))
        end
        if blasts[stage] and elapsed >= blasts[stage][1] then
            if unit:isExist() then
                local transform = unit:getPosition()
                local point = {}
                for _, axis in ipairs({ "x", "y", "z" }) do
                    point[axis] = transform.p[axis] - 2 * transform.x[axis] + 1.1 * transform.y[axis] + side * 4.5 * transform.z[axis]
                end
                env.info(string.format("KC390_AI_WING_BLAST stage=%d power=%.1f", stage, blasts[stage][2]))
                trigger.action.explosion(point, blasts[stage][2])
            end
            stage = stage + 1
        end
        if elapsed >= 26 then
            env.info("KC390_AI_RESULT OBSERVED")
            trigger.action.setUserFlag("KC390_AI_DONE", 1)
        end
    end)
    if not ok then env.error("KC390_AI_RESULT ERROR " .. tostring(failure)); trigger.action.setUserFlag("KC390_AI_DONE", 1); return end
    if currentTime - started < 26 then return currentTime + 0.1 end
end, nil, timer.getTime() + 0.1)
]=]
elseif scenario == "Glass" then
    runtime = [=[
if KC390_AI_RUNNING then return end
KC390_AI_RUNNING = true
local started = timer.getTime()
local unit = assert(Unit.getByName("GLASS_KC390"))
env.info("KC390_AI_START glass id=" .. unit:getID())
timer.scheduleFunction(function(_, currentTime)
    if currentTime - started < 22 then return currentTime + 0.5 end
    env.info("KC390_AI_RESULT OBSERVED")
    trigger.action.setUserFlag("KC390_AI_DONE", 1)
end, nil, timer.getTime() + 0.5)
]=]
elseif scenario == "Views" or scenario == "ViewsAir" then
    runtime = [=[
if KC390_AI_RUNNING then return end
KC390_AI_RUNNING = true
local started = timer.getTime()
local unit = assert(Unit.getByName("VIEWS_KC390"))
env.info("KC390_AI_START views id=" .. unit:getID())
timer.scheduleFunction(function(_, currentTime)
    local values={}
    for argument=900,904 do values[#values+1]=argument.."="..unit:getDrawArgumentValue(argument) end
    env.info(string.format("KC390_AI_VIEWS_STATE time=%.1f air=%s life=%.1f %s",currentTime-started,tostring(unit:inAir()),unit:getLife(),table.concat(values," ")))
    if currentTime - started < 30 then return currentTime + 1 end
    env.info("KC390_AI_RESULT OBSERVED")
    trigger.action.setUserFlag("KC390_AI_DONE", 1)
end, nil, timer.getTime() + 0.5)
]=]
elseif scenario == "Takeoff" then
    runtime = "local name = " .. string.format("%q", prototype.name) .. "\n" .. [=[
if KC390_AI_RUNNING then return end
KC390_AI_RUNNING = true
env.info("KC390_AI_START takeoff")
local started = timer.getTime()
local first = assert(Unit.getByName(name)):getPoint()
local sample = 0
timer.scheduleFunction(function(_, currentTime)
    local ok, finished = pcall(function()
        local unit = assert(Unit.getByName(name), "Takeoff aircraft disappeared")
        assert(unit:isExist() and unit:getLife() == 20, "Ground collision or damage during takeoff")
        local point = unit:getPoint()
        local velocity = unit:getVelocity()
        local speed = math.sqrt(velocity.x^2 + velocity.y^2 + velocity.z^2)
        local agl = point.y - land.getHeight({ x = point.x, y = point.z })
        local gear = unit:getDrawArgumentValue(0)
        local distance = math.sqrt((point.x - first.x)^2 + (point.z - first.z)^2)
        sample = sample + 1
        if sample % 5 == 1 then
            env.info(string.format("KC390_AI_TAKEOFF time=%.1f life=%.1f speed=%.2f agl=%.2f gear=%.3f distance=%.1f fan1=%.6f fan2=%.6f doors=%.3f,%.3f,%.3f defl=%.3f,%.3f native18=%.3f", currentTime - started, unit:getLife(), speed, agl, gear, distance, unit:getDrawArgumentValue(407), unit:getDrawArgumentValue(408), unit:getDrawArgumentValue(900), unit:getDrawArgumentValue(901), unit:getDrawArgumentValue(902), unit:getDrawArgumentValue(903), unit:getDrawArgumentValue(904), unit:getDrawArgumentValue(18)))
        end
        if unit:inAir() and agl > 40 and gear < 0.1 and distance > 500 then
            env.info(string.format("KC390_AI_TAKEOFF PASS time=%.1f speed=%.2f agl=%.2f gear=%.3f", currentTime - started, speed, agl, gear))
            env.info("KC390_AI_RESULT PASS")
            trigger.action.setUserFlag("KC390_AI_DONE", 1)
            return true
        end
        if currentTime - started > 290 then error("Takeoff was not completed within 290 simulation seconds") end
    end)
    if not ok then
        env.error("KC390_AI_RESULT ERROR " .. tostring(finished))
        trigger.action.setUserFlag("KC390_AI_DONE", 1)
        return
    end
    if not finished then return currentTime + 2 end
end, nil, timer.getTime() + 2)
]=]
elseif scenario == "Landing" then
    runtime = [=[
if KC390_AI_RUNNING then return end
KC390_AI_RUNNING = true
env.info("KC390_AI_START landing")
local started, touchdown, previous, lastLog = timer.getTime(), nil, nil, -10
local airborne = false
timer.scheduleFunction(function(_, currentTime)
    local ok, finished = pcall(function()
        local unit = assert(Unit.getByName("LANDING_KC390"), "Landing aircraft disappeared")
        assert(unit:isExist() and unit:getLife() == 20, "Collision or damage during landing")
        local point, velocity = unit:getPoint(), unit:getVelocity()
        local speed = math.sqrt(velocity.x^2 + velocity.y^2 + velocity.z^2)
        local agl = point.y - land.getHeight({ x = point.x, y = point.z })
        local inAir = unit:inAir()
        local nose, left, right = unit:getDrawArgumentValue(0), unit:getDrawArgumentValue(5), unit:getDrawArgumentValue(3)
        airborne = airborne or inAir
        if currentTime - lastLog >= 5 then
            env.info(string.format("KC390_AI_LANDING time=%.1f life=%.1f speed=%.2f agl=%.2f vy=%.3f gear=%.3f,%.3f,%.3f air=%s x=%.1f z=%.1f             doors=%.3f,%.3f,%.3f defl=%.3f,%.3f native18=%.3f",
                            currentTime - started, unit:getLife(), speed, agl, velocity.y, nose, left, right, tostring(inAir), point.x, point.z, unit:getDrawArgumentValue(900), unit:getDrawArgumentValue(901), unit:getDrawArgumentValue(902), unit:getDrawArgumentValue(903), unit:getDrawArgumentValue(904), unit:getDrawArgumentValue(18)))
            lastLog = currentTime
        end
        if airborne and not inAir and not touchdown then
            assert(previous, "Missing airborne landing sample")
            local surface = land.getSurfaceType({ x = point.x, y = point.z })
            env.info(string.format("KC390_AI_TOUCHDOWN time=%.2f speed=%.2f vy=%.3f surface=%d gear=%.3f,%.3f,%.3f",
                currentTime - started, speed, previous.vy, surface, nose, left, right))
            assert(surface == land.SurfaceType.RUNWAY, "Touchdown outside runway")
            assert(nose >= 0.95 and left >= 0.95 and right >= 0.95, "Landing gear not fully extended")
            assert(previous.vy >= -4, "Hard landing: descent exceeds 4 m/s")
            touchdown = currentTime
        end
        if touchdown and not inAir and currentTime - touchdown >= 15 and speed < 12 then
            env.info(string.format("KC390_AI_LANDING PASS rollout=%.1f speed=%.2f life=%.1f", currentTime - touchdown, speed, unit:getLife()))
            env.info("KC390_AI_RESULT PASS")
            trigger.action.setUserFlag("KC390_AI_DONE", 1)
            return true
        end
        assert(currentTime - started < 530, "Landing/rollout did not finish within 530 simulation seconds")
        previous = { vy = velocity.y }
    end)
    if not ok then
        env.error("KC390_AI_RESULT ERROR " .. tostring(finished))
        trigger.action.setUserFlag("KC390_AI_DONE", 1)
        return
    end
    if not finished then return currentTime + 0.1 end
end, nil, timer.getTime() + 0.1)
]=]
elseif scenario == "Fans" then
    runtime = [=[
if KC390_AI_RUNNING then return end
KC390_AI_RUNNING = true
env.info("KC390_AI_START fans")
local started, samples = timer.getTime(), 0
local names, arguments = { "FAN_COLD", "FAN_RUNNING", "FAN_NATIVE" }, { 21, 22, 407, 408 }
local measurements = { FAN_COLD = {}, FAN_RUNNING = {}, FAN_NATIVE = {} }
timer.scheduleFunction(function(_, currentTime)
    local ok, finished = pcall(function()
        samples = samples + 1
        for _, name in ipairs(names) do
            local unit = assert(Unit.getByName(name), "Fan test aircraft disappeared")
            assert(unit:isExist() and unit:getLife() > 0, "Unexpected fan test aircraft damage")
            if name ~= "FAN_NATIVE" then assert(unit:getLife() == 20, "Unexpected KC-390 damage") end
            assert(unit:inAir() == (name ~= "FAN_COLD"), "Unexpected fan test aircraft state")
            for _, argument in ipairs(arguments) do
                local value = unit:getDrawArgumentValue(argument)
                assert(type(value) == "number" and value == value and math.abs(value) <= 1, "Invalid fan argument")
                local measurement = measurements[name][argument]
                if not measurement then
                    measurement = { minimum = value, maximum = value, previous = value, changes = 0, windows = { 0, 0, 0, 0 } }
                    measurements[name][argument] = measurement
                end
                if math.abs(value - measurement.previous) > 0.00001 then
                    measurement.changes = measurement.changes + 1
                    local window = math.min(4, math.floor((currentTime - started) / 3) + 1)
                    measurement.windows[window] = measurement.windows[window] + 1
                end
                measurement.minimum = math.min(measurement.minimum, value)
                measurement.maximum = math.max(measurement.maximum, value)
                measurement.previous = value
            end
        end
        if currentTime - started < 12 then return false end
        for _, name in ipairs(names) do
            for _, argument in ipairs(arguments) do
                local measurement = measurements[name][argument]
                env.info(string.format("KC390_AI_FANS name=%s arg=%d min=%.6f max=%.6f changes=%d samples=%d windows=%s", name, argument, measurement.minimum, measurement.maximum, measurement.changes, samples, table.concat(measurement.windows, ",")))
            end
        end
        for _, argument in ipairs({ 407, 408 }) do
            local running, cold = measurements.FAN_RUNNING[argument], measurements.FAN_COLD[argument]
            local native = measurements.FAN_NATIVE[argument]
            assert(native.changes >= 12, "Native fan reference did not animate; enable rendering")
            assert(running.changes >= native.changes * 0.8 and running.maximum - running.minimum > 0.5, "Running fan did not follow native rotations: " .. argument)
            for _, changes in ipairs(running.windows) do assert(changes >= 3, "Fan rotation was not sustained: " .. argument) end
            assert(cold.changes == 0, "Fan rotated with engines stopped in zero wind: " .. argument)
        end
        env.info("KC390_AI_RESULT PASS")
        trigger.action.setUserFlag("KC390_AI_DONE", 1)
        return true
    end)
    if not ok then
        env.error("KC390_AI_RESULT ERROR " .. tostring(finished))
        trigger.action.setUserFlag("KC390_AI_DONE", 1)
        return
    end
    if not finished then return currentTime + 0.073 end
end, nil, timer.getTime() + 0.073)
]=]
elseif scenario == "Turns" then
    runtime = [=[
if KC390_AI_RUNNING then return end
KC390_AI_RUNNING = true
env.info("KC390_AI_START turns")
local started, lastReport, maxBank = timer.getTime(), -100, 0
local watched = { 18, 19, 20, 30, 31, 900, 901, 902, 903, 904 }
local peak = {}
timer.scheduleFunction(function(_, currentTime)
    local ok, finished = pcall(function()
        local unit = assert(Unit.getByName("TURNS_KC390"), "Turns aircraft disappeared")
        local elapsed = currentTime - started
        local position = unit:getPosition()
        local bank = math.deg(math.asin(math.max(-1, math.min(1, position.z.y))))
        maxBank = math.max(maxBank, math.abs(bank))
        for _, argument in ipairs(watched) do
            local value = unit:getDrawArgumentValue(argument)
            peak[argument] = peak[argument] or { minimum = value, maximum = value }
            peak[argument].minimum, peak[argument].maximum = math.min(peak[argument].minimum, value), math.max(peak[argument].maximum, value)
        end
        if elapsed - lastReport >= 5 then
            lastReport = elapsed
            local fields = {}
            for _, argument in ipairs(watched) do fields[#fields + 1] = string.format("%d=%.3f", argument, unit:getDrawArgumentValue(argument)) end
            env.info(string.format("KC390_AI_TURNS time=%.0f bank=%.1f life=%.1f air=%s %s", elapsed, bank, unit:getLife(), tostring(unit:inAir()), table.concat(fields, " ")))
        end
        if elapsed < 240 then return false end
        for _, argument in ipairs(watched) do
            env.info(string.format("KC390_AI_TURNS_PEAK arg=%d min=%.3f max=%.3f", argument, peak[argument].minimum, peak[argument].maximum))
        end
        env.info(string.format("KC390_AI_TURNS_MAXBANK %.1f", maxBank))
        env.info("KC390_AI_RESULT OBSERVED")
        trigger.action.setUserFlag("KC390_AI_DONE", 1)
        return true
    end)
    if not ok then
        env.error("KC390_AI_RESULT ERROR " .. tostring(finished))
        trigger.action.setUserFlag("KC390_AI_DONE", 1)
        return
    end
    if not finished then return currentTime + 0.5 end
end, nil, timer.getTime() + 0.5)
]=]
elseif scenario == "Revo" then
    runtime = "local observeSeconds = " .. observeSeconds .. "\nlocal receiverType = " .. string.format("%q", receiverType) .. "\nlocal baskets = " .. serialize(TANKER_BASKETS[tankerType] or error("Unknown tanker " .. tankerType)) .. "\nlocal tankerType = " .. string.format("%q", tankerType) .. "\n" .. [=[
if KC390_AI_RUNNING then return end
KC390_AI_RUNNING = true
env.info("KC390_AI_START revo receiver=" .. receiverType)
local started, lastReport = timer.getTime(), -100
local contacts, contactStart, longest, firstFuel, bestFuel, firstContact, receiverLife = 0, nil, 0, nil, 0, nil, nil
local watched = {}
for argument = 0, 1300 do watched[#watched + 1] = argument end
local peak = {}
local scanned, scanState = nil, {}
world.addEventHandler({ onEvent = function(_, event)
    if event.id == world.event.S_EVENT_REFUELING or event.id == world.event.S_EVENT_REFUELING_STOP then
        local name = event.initiator and event.initiator.getName and event.initiator:getName() or "?"
        local now = timer.getTime()
        env.info(string.format("KC390_AI_REVO event=%s unit=%s time=%.1f", event.id == world.event.S_EVENT_REFUELING and "REFUELING" or "REFUELING_STOP", name, now - started))
        if event.id == world.event.S_EVENT_REFUELING then
            contacts, contactStart, firstContact = contacts + 1, now, firstContact or (now - started)
            -- Receptacle estimate: the connection happens with the receptacle on the basket, so the basket expressed in the receiver's body frame is the receptacle position.
            local tanker, receiver = Unit.getByName("Aerial-1-1"), Unit.getByName("Aerial-2-1")
            if tanker and receiver and tanker:isExist() and receiver:isExist() then
                local tp, rp = tanker:getPosition(), receiver:getPosition()
                for side, basket in pairs(baskets) do
                    local w = { x = tp.p.x + basket[1] * tp.x.x + basket[2] * tp.y.x + basket[3] * tp.z.x,
                                y = tp.p.y + basket[1] * tp.x.y + basket[2] * tp.y.y + basket[3] * tp.z.y,
                                z = tp.p.z + basket[1] * tp.x.z + basket[2] * tp.y.z + basket[3] * tp.z.z }
                    local dx, dy, dz = w.x - rp.p.x, w.y - rp.p.y, w.z - rp.p.z
                    local f, u, r = dx * rp.x.x + dy * rp.x.y + dz * rp.x.z, dx * rp.y.x + dy * rp.y.y + dz * rp.y.z, dx * rp.z.x + dy * rp.z.y + dz * rp.z.z
                    env.info(string.format("KC390_AI_REVO_TIP receiver=%s basket=%s tip=%.2f,%.2f,%.2f range=%.2f", receiverType, side, f, u, r, math.sqrt(f * f + u * u + r * r)))
                end
            end
        elseif contactStart then
            longest, contactStart = math.max(longest, now - contactStart), nil
        end
    end
end })
timer.scheduleFunction(function(_, currentTime)
    local ok, finished = pcall(function()
        local elapsed = currentTime - started
        local tanker, receiver = Unit.getByName("Aerial-1-1"), Unit.getByName("Aerial-2-1")
        assert(tanker and tanker:isExist(), "Tanker disappeared")
        for _, argument in ipairs(watched) do
            local value = tanker:getDrawArgumentValue(argument)
            peak[argument] = peak[argument] or { minimum = value, maximum = value }
            peak[argument].minimum, peak[argument].maximum = math.min(peak[argument].minimum, value), math.max(peak[argument].maximum, value)
        end
        local distance, fuel = -1, -1
        if elapsed - (scanned or -10) >= 1 then
            scanned = elapsed
            local changes = {}
            for n = 0, 1300 do
                local v = tanker:getDrawArgumentValue(n)
                local old = scanState[n]
                if old == nil then scanState[n] = v elseif math.abs(v - old) >= 0.02 then scanState[n] = v; changes[#changes + 1] = string.format("%d=%.2f", n, v) end
            end
            if #changes > 0 then env.info(string.format("KC390_AI_REVO_ARGS time=%.0f %s", elapsed, table.concat(changes, ","))) end
        end
        if receiver and receiver:isExist() then
            local a, b = tanker:getPoint(), receiver:getPoint()
            distance, fuel, receiverLife = math.sqrt((a.x - b.x)^2 + (a.y - b.y)^2 + (a.z - b.z)^2), receiver:getFuel(), receiver:getLife()
            if not firstFuel then
                local desc=receiver:getDesc()
                env.info("KC390_AI_RECEIVER_DESC receiver="..receiverType.." fuelMassMax="..tostring(desc.fuelMassMax))
            end
            firstFuel = firstFuel or fuel
            bestFuel = math.max(bestFuel, fuel)
        end
        if elapsed - lastReport >= 1 then
            lastReport = elapsed
            local fields = {}
            for _, argument in ipairs(watched) do fields[#fields + 1] = string.format("%d=%.3f", argument, tanker:getDrawArgumentValue(argument)) end
            local velocity = tanker:getVelocity()
            env.info(string.format("KC390_AI_REVO time=%.0f speed=%.1f alt=%.0f life=%.1f receiverDistance=%.0f receiverFuel=%.3f", elapsed, math.sqrt(velocity.x^2 + velocity.y^2 + velocity.z^2), tanker:getPoint().y, tanker:getLife(), distance, fuel))
            for start = 1, #fields, 64 do
                env.info(string.format("KC390_AI_REVO_ALL time=%.0f %s", elapsed, table.concat(fields," ",start,math.min(start+63,#fields))))
            end
        end
        if contactStart then longest = math.max(longest, currentTime - contactStart) end
        local gain = firstFuel and (bestFuel - firstFuel) or 0
        local done = observeSeconds > 0 and elapsed >= observeSeconds or observeSeconds == 0 and (gain >= 0.08 or elapsed > 200 or not (receiver and receiver:isExist()))
        if not done then return false end
        for _, argument in ipairs(watched) do
            env.info(string.format("KC390_AI_REVO_PEAK arg=%d min=%.3f max=%.3f", argument, peak[argument].minimum, peak[argument].maximum))
        end
        env.info(string.format("KC390_AI_REVO_SUMMARY receiver=%s contacts=%d firstContact=%s longest=%.1f fuelGain=%.3f receiverLife=%s", receiverType, contacts, tostring(firstContact), longest, gain, tostring(receiverLife)))
        env.info(observeSeconds > 0 and "KC390_AI_RESULT OBSERVED" or gain >= 0.08 and "KC390_AI_RESULT OBSERVED" or "KC390_AI_RESULT FAIL insufficient fuel transfer")
        trigger.action.setUserFlag("KC390_AI_DONE", 1)
        return true
    end)
    if not ok then
        env.error("KC390_AI_RESULT ERROR " .. tostring(finished))
        trigger.action.setUserFlag("KC390_AI_DONE", 1)
        return
    end
    if not finished then return currentTime + 1 end
end, nil, timer.getTime() + 1)
]=]
elseif scenario == "Doors" then
    runtime = [=[
if KC390_AI_RUNNING then return end
KC390_AI_RUNNING = true
env.info("KC390_AI_START doors")
local started, lastReport = timer.getTime(), -100
local names = { "DOORS_GROUND_KC390", "DOORS_GROUND_KC130", "DOORS_GROUND_C130", "DOORS_AIR_KC390", "DOORS_AIR_KC130", "DOORS_AIR_C130" }
local watched = { 0, 2, 3, 5, 13, 15, 18, 19, 20, 30, 31, 38, 900, 901, 902, 903, 904 }
local highest = 1000
local stats = {}
timer.scheduleFunction(function(_, currentTime)
    local ok, finished = pcall(function()
        local elapsed = currentTime - started
        for _, name in ipairs(names) do
            local unit = Unit.getByName(name)
            if unit and unit:isExist() then
                local unitStats = stats[name] or {}
                stats[name] = unitStats
                for argument = 0, highest do
                    local value = unit:getDrawArgumentValue(argument)
                    local item = unitStats[argument]
                    if not item then
                        item = { minimum = value, maximum = value, first = value }
                        unitStats[argument] = item
                    end
                    item.minimum, item.maximum, item.last = math.min(item.minimum, value), math.max(item.maximum, value), value
                end
                if elapsed - lastReport >= 10 or elapsed >= 40 and not stats.final then
                    local fields = {}
                    for _, argument in ipairs(watched) do fields[#fields + 1] = string.format("%d=%.3f", argument, unit:getDrawArgumentValue(argument)) end
                    env.info(string.format("KC390_AI_DOORS time=%.1f name=%s type=%s air=%s %s", elapsed, name, unit:getTypeName(), tostring(unit:inAir()), table.concat(fields, " ")))
                end
            else
                env.info("KC390_AI_DOORS missing " .. name)
            end
        end
        if elapsed - lastReport >= 10 then lastReport = elapsed end
        if elapsed < 40 then return false end
        stats.final = true
        for _, name in ipairs(names) do
            local unitStats, entries = stats[name], {}
            if unitStats then
                for argument = 0, highest do
                    local item = unitStats[argument]
                    if item and (math.abs(item.maximum) > 0.0001 or math.abs(item.minimum) > 0.0001) then
                        entries[#entries + 1] = string.format("%d:%.3f/%.3f/%.3f", argument, item.first, item.minimum, item.maximum)
                    end
                end
                for index = 1, #entries, 12 do
                    env.info(string.format("KC390_AI_DOORS_NONZERO name=%s [arg:first/min/max] %s", name, table.concat(entries, " ", index, math.min(index + 11, #entries))))
                end
            end
        end
        env.info("KC390_AI_RESULT OBSERVED")
        trigger.action.setUserFlag("KC390_AI_DONE", 1)
        return true
    end)
    if not ok then
        env.error("KC390_AI_RESULT ERROR " .. tostring(finished))
        trigger.action.setUserFlag("KC390_AI_DONE", 1)
        return
    end
    if not finished then return currentTime + 1 end
end, nil, timer.getTime() + 1)
]=]
end
if scenario == "Damage" then runtime = "local require_visual_damage = " .. tostring(rendered) .. "\n" .. runtime end
assert(loadstring(runtime))
mission.trigrules = { {
    comment = "KC390 AI validation", eventlist = "", predicate = "triggerStart", rules = {},
    actions = { { predicate = "a_do_script", text = runtime } },
} }
mission.trig = {
    actions = { [1] = "a_do_script(" .. string.format("%q", runtime) .. ");" },
    conditions = { [1] = "return(true);" },
    funcStartup = { [1] = "if mission.trig.conditions[1]() then mission.trig.actions[1]() end; mission.trig.funcStartup[1] = nil;" },
    events = {}, custom = {}, func = {}, flag = { [1] = true }, customStartup = {},
}
for _, source in pairs(mission.trig.actions) do assert(loadstring(source)) end
for _, source in pairs(mission.trig.conditions) do assert(loadstring(source)) end
for _, source in pairs(mission.trig.funcStartup) do assert(loadstring(source)) end
write(work .. "/staged/mission", "mission = " .. serialize(mission))
assert(loadfile(work .. "/options.before.lua"))()
options.VR.enable = false
options.miscellaneous.launcher = false
options.graphics.fullScreen = false
options.graphics.width, options.graphics.height = 960, 540
options.graphics.preloadRadius = 10000
if rendered then
    options.graphics.Upscaling, options.graphics.AA, options.graphics.MSAA = "OFF", "OFF", 0
    options.graphics.maxFPS, options.graphics.ScreenshotExt = 30, "png"
    options.difficulty.externalViews, options.difficulty.spectatorExternalViews = true, true
    options.difficulty.labels = 0
end
if scenario == "Wings" or scenario == "Missile" then options.graphics.width, options.graphics.height = 1280, 720 end
if scenario == "Glass" or scenario == "Views" or scenario == "ViewsAir" then options.graphics.width, options.graphics.height = 1920, 1080 end
if scenario == "Views" or scenario == "ViewsAir" then
    write(profile .. "/Scripts/Export.lua", [=[
-- Offsets are in the aircraft frame (forward, right, up) from the look-at point near the rear doors/ramp.
local shots = {
    { at = 4, id = 1, look = { -6, 0.5, 0 }, offset = { 0, -22, 4 } },
    { at = 8, id = 2, look = { -6, 0.5, 0 }, offset = { 0, 22, 4 } },
    { at = 12, id = 3, look = { -8, 0.0, 0 }, offset = { -24, 0, 2 } },
    { at = 16, id = 4, look = { -4, -1.0, 0 }, offset = { 4, -12, -9 } },
    { at = 20, id = 5, look = { -4, -1.0, 0 }, offset = { 4, 12, -9 } },
    { at = 24, id = 6, look = { 0, 0.0, 0 }, offset = { 0, -45, 15 } },
}
local targetId, lastPosition, lastHeading, started, nextShot = nil, nil, nil, nil, 1
local function normalize(vector)
    local length = math.sqrt(vector.x^2 + vector.y^2 + vector.z^2)
    return { x = vector.x / length, y = vector.y / length, z = vector.z / length }
end
function LuaExportAfterNextFrame()
    local current = LoGetModelTime()
    if not started then started = current end
    if not targetId then
        for identifier, object in pairs(LoGetWorldObjects() or {}) do
            if object.Name == "KC-390" and object.Position then targetId = identifier end
        end
    end
    local target = current - started < 28 and targetId and LoGetObjectById(targetId)
    if target and target.Position and target.Heading then lastPosition, lastHeading = target.Position, target.Heading end
    if not lastPosition then return end
    local shot = shots[math.min(nextShot, #shots)]
    local ahead = { x = math.cos(lastHeading), z = math.sin(lastHeading) }
    local rightward = { x = -math.sin(lastHeading), z = math.cos(lastHeading) }
    local function place(local_)
        return { x = lastPosition.x + ahead.x * local_[1] + rightward.x * local_[2],
                 y = lastPosition.y + local_[3],
                 z = lastPosition.z + ahead.z * local_[1] + rightward.z * local_[2] }
    end
    local look = place(shot.look)
    local position = place({ shot.look[1] + shot.offset[1], shot.look[2] + shot.offset[2], shot.look[3] + shot.offset[3] })
    local forward = normalize({ x = look.x - position.x, y = look.y - position.y, z = look.z - position.z })
    local right = normalize({ x = -forward.z, y = 0, z = forward.x })
    local up = { x = right.y * forward.z - right.z * forward.y, y = right.z * forward.x - right.x * forward.z, z = right.x * forward.y - right.y * forward.x }
    if current - started < 28 then LoSetCameraPosition({ p = position, x = forward, y = up, z = right }) end
    if nextShot <= #shots and current - started >= shots[nextShot].at then
        local camera = LoGetCameraPosition()
        local error = math.sqrt((camera.p.x - position.x)^2 + (camera.p.y - position.y)^2 + (camera.p.z - position.z)^2)
        log.write("KC390_AI_CAMERA", log.INFO, string.format("shot=%d time=%.2f error=%.4f", shots[nextShot].id, current - started, error))
        local request = io.open(lfs.writedir() .. "wing-capture.txt", "w")
        if request then request:write("glass-" .. shots[nextShot].id); request:close() end
        nextShot = nextShot + 1
    end
end
]=])
end
write(profile .. "/Config/options.lua", "options = " .. serialize(options))
if scenario == "Glass" then
    write(profile .. "/Scripts/Export.lua", [=[
-- Each capture looks at the cockpit from ahead of the nose; the camera cannot go closer than about 13 m, so the images are cropped later.
local shots = {
    { at = 5, id = 1, forward = 1.0, side = 0.0, height = 0.15, distance = 14 },
    { at = 9, id = 2, forward = 0.9, side = -0.45, height = 0.2, distance = 14 },
    { at = 13, id = 3, forward = 0.9, side = 0.45, height = 0.2, distance = 14 },
    { at = 17, id = 4, forward = 0.7, side = -0.7, height = 0.55, distance = 14 },
}
local targetId, lastPosition, lastHeading, started, nextShot = nil, nil, nil, nil, 1
local function normalize(vector)
    local length = math.sqrt(vector.x^2 + vector.y^2 + vector.z^2)
    return { x = vector.x / length, y = vector.y / length, z = vector.z / length }
end
function LuaExportAfterNextFrame()
    local current = LoGetModelTime()
    if not started then started = current end
    if not targetId then
        for identifier, object in pairs(LoGetWorldObjects() or {}) do
            if object.Name == "KC-390" and object.Position then targetId = identifier end
        end
    end
    local target = current - started < 19 and targetId and LoGetObjectById(targetId)
    if target and target.Position and target.Heading then lastPosition, lastHeading = target.Position, target.Heading end
    if not lastPosition then return end
    local ahead = { x = math.cos(lastHeading), y = 0, z = math.sin(lastHeading) }
    local rightward = { x = -math.sin(lastHeading), y = 0, z = math.cos(lastHeading) }
    local shot = shots[math.min(nextShot, #shots)]
    local look = { x = lastPosition.x + ahead.x * 9.5, y = lastPosition.y + 0.6, z = lastPosition.z + ahead.z * 9.5 }
    local offset = { x = ahead.x * shot.forward + rightward.x * shot.side, y = shot.height, z = ahead.z * shot.forward + rightward.z * shot.side }
    offset = normalize(offset)
    local position = { x = look.x + offset.x * shot.distance, y = look.y + offset.y * shot.distance, z = look.z + offset.z * shot.distance }
    local forward = normalize({ x = look.x - position.x, y = look.y - position.y, z = look.z - position.z })
    local right = normalize({ x = -forward.z, y = 0, z = forward.x })
    local up = { x = right.y * forward.z - right.z * forward.y, y = right.z * forward.x - right.x * forward.z, z = right.x * forward.y - right.y * forward.x }
    if current - started < 19 then LoSetCameraPosition({ p = position, x = forward, y = up, z = right }) end
    if nextShot <= #shots and current - started >= shots[nextShot].at then
        local camera = LoGetCameraPosition()
        local error = math.sqrt((camera.p.x - position.x)^2 + (camera.p.y - position.y)^2 + (camera.p.z - position.z)^2)
        log.write("KC390_AI_CAMERA", log.INFO, string.format("shot=%d time=%.2f error=%.4f", shots[nextShot].id, current - started, error))
        local request = io.open(lfs.writedir() .. "wing-capture.txt", "w")
        if request then request:write("glass-" .. shots[nextShot].id); request:close() end
        nextShot = nextShot + 1
    end
end
]=])
end
if scenario == "Wings" or scenario == "Missile" then
    local cameraConfig = scenario == "Missile" and ("local reference = { x = " .. cameraTarget.x .. ", z = " .. cameraTarget.y .. " }\nlocal capturePrefix = 'missile-'\n") or "local reference = nil\nlocal capturePrefix = 'wing-'\n"
    write(profile .. "/Scripts/Export.lua", cameraConfig .. [=[
local targetId, lastPosition, started, nextCapture, samples = nil, nil, nil, 5, 0
local function normalize(vector)
    local length = math.sqrt(vector.x^2 + vector.y^2 + vector.z^2)
    return { x = vector.x / length, y = vector.y / length, z = vector.z / length }
end
function LuaExportAfterNextFrame()
    local current = LoGetModelTime()
    if not started then started = current end
    if not targetId then
        local nearest = math.huge
        for identifier, object in pairs(LoGetWorldObjects() or {}) do
            if object.Name == "KC-390" and object.Position then
                local distance = reference and ((object.Position.x - reference.x)^2 + (object.Position.z - reference.z)^2) or 0
                if distance < nearest then targetId, nearest = identifier, distance end
            end
        end
    end
    local target = current - started < 19 and targetId and LoGetObjectById(targetId)
    if target and target.Position then lastPosition = target.Position end
    if not lastPosition then return end
    local position = { x = lastPosition.x - 38, y = lastPosition.y + 30, z = lastPosition.z - 43 }
    local forward = normalize({ x = lastPosition.x - 5 - position.x, y = lastPosition.y - position.y, z = lastPosition.z - position.z })
    local right = normalize({ x = -forward.z, y = 0, z = forward.x })
    local up = { x = right.y * forward.z - right.z * forward.y, y = right.z * forward.x - right.x * forward.z, z = right.x * forward.y - right.y * forward.x }
    if current - started < 19 then LoSetCameraPosition({ p = position, x = forward, y = up, z = right }) end
    samples = samples + 1
    if current - started >= nextCapture then
        local camera = LoGetCameraPosition()
        local error = math.sqrt((camera.p.x - position.x)^2 + (camera.p.y - position.y)^2 + (camera.p.z - position.z)^2)
        log.write("KC390_AI_CAMERA", log.INFO, string.format("time=%.2f target=%s error=%.4f samples=%d", current - started, tostring(targetId), error, samples))
        local request = io.open(lfs.writedir() .. "wing-capture.txt", "w")
        local captureNumber = capturePrefix == 'missile-' and math.floor(nextCapture * 1000 + 0.5) or nextCapture
        if request then request:write(capturePrefix .. captureNumber); request:close() end
        nextCapture = nextCapture + (capturePrefix == 'missile-' and 0.5 or (nextCapture < 17 and 4 or 1))
    end
end
]=])
end
if captureTanker or captureReceiver then
    write(profile .. "/Scripts/Export.lua", "local captureReceiver=" .. tostring(captureReceiver) .. "\nlocal receiverType=" .. string.format("%q",receiverType) .. "\n" .. [=[
local targetId, targetName, started, nextShot = nil, nil, nil, captureReceiver and 20 or 30
local function normal(v)
    local n = math.sqrt(v.x*v.x + v.y*v.y + v.z*v.z)
    return {x=v.x/n,y=v.y/n,z=v.z/n}
end
function LuaExportAfterNextFrame()
    local now = LoGetModelTime()
    started = started or now
    local want = captureReceiver and now-started<25 and receiverType or "KC-390"
    if want~=targetName then targetId=nil;targetName=want end
    if not targetId then
        for id, object in pairs(LoGetWorldObjects() or {}) do
            if object.Name == want and object.Position then targetId = id end
        end
    end
    local target = targetId and LoGetObjectById(targetId)
    if not (target and target.Position and target.Heading) then return end
    local p, h = target.Position, target.Heading
    local look = {x=p.x-12*math.cos(h),y=p.y-1,z=p.z-12*math.sin(h)}
    local eye = {x=p.x-46*math.cos(h),y=p.y-9,z=p.z-46*math.sin(h)}
    if targetName==receiverType then
        look={x=p.x+5*math.cos(h)-0.805*math.sin(h),y=p.y+0.890,z=p.z+5*math.sin(h)+0.805*math.cos(h)}
        eye={x=look.x+3*math.cos(h)-7*math.sin(h),y=look.y+2,z=look.z+3*math.sin(h)+7*math.cos(h)}
    end
    local forward = normal({x=look.x-eye.x,y=look.y-eye.y,z=look.z-eye.z})
    local right = normal({x=-forward.z,y=0,z=forward.x})
    local up = {x=right.y*forward.z-right.z*forward.y,y=right.z*forward.x-right.x*forward.z,z=right.x*forward.y-right.y*forward.x}
    LoSetCameraPosition({p=eye,x=forward,y=up,z=right})
    if now-started >= nextShot then
        local camera=LoGetCameraPosition()
        local error=math.sqrt((camera.p.x-eye.x)^2+(camera.p.y-eye.y)^2+(camera.p.z-eye.z)^2)
        log.write("KC390_AI_CAMERA",log.INFO,string.format("REVO rear shot=%d time=%.1f error=%.3f",nextShot/30,now-started,error))
        local f=io.open(lfs.writedir().."wing-capture.txt","w")
        if f then f:write(targetName==receiverType and "probe-1" or "glass-"..nextShot/30);f:close() end
        nextShot=nextShot==20 and 30 or nextShot+30
    end
end
]=])
end
local limit = scenario == "Landing" and 540 or scenario == "Takeoff" and 300 or scenario == "Fans" and 25 or (scenario == "Wings" or scenario == "Glass" or scenario == "Views" or scenario == "ViewsAir") and 32 or scenario == "Missile" and 175 or scenario == "Revo" and 400 or scenario == "Turns" and 260 or 75
write(profile .. "/Scripts/Hooks/kc390_ai_test.lua", "local runtime = " .. string.format("%q", runtime) .. "\nlocal limit = " .. limit .. "\n" .. [=[
local callbacks, startedAt, injected = {}, nil, false
local lastCheck = 0
log.write("KC390_AI_HOOK", log.INFO, "profile=" .. lfs.writedir())
function callbacks.onMissionLoadEnd() DCS.setPause(false) end
function callbacks.onSimulationStart() startedAt = DCS.getModelTime(); DCS.setPause(false) end
function callbacks.onSimulationFrame()
    if DCS.getPause() then DCS.setPause(false) end
    if startedAt and not injected and DCS.getModelTime() - startedAt > 1 then
        local result, success = net.dostring_in("mission", "a_do_script(" .. string.format("%q", runtime) .. ")")
        log.write("KC390_AI_HOOK", log.INFO, "injection=" .. tostring(result) .. "; success=" .. tostring(success))
        injected = true
    end
    if startedAt and DCS.getModelTime() - lastCheck > 1 then
        lastCheck = DCS.getModelTime()
        local result = net.dostring_in("mission", "return tostring(trigger.misc.getUserFlag('KC390_AI_DONE'))")
        if tonumber(result) == 1 then
            local file = io.open(lfs.writedir() .. "kc390-complete.txt", "w")
            if file then file:write("COMPLETE"); file:close() end
            DCS.exitProcess()
        end
    end
    if startedAt and DCS.getModelTime() - startedAt > limit then DCS.exitProcess() end
end
DCS.setUserCallbacks(callbacks)
]=])
print("PASS: isolated AI mission and all nested scripts compile under " .. _VERSION)