-- QA9 suite "revo" (R3) - mission-scripting half. A drogue tanker (KC130: two baskets, left and right) is spawned ahead of the Player on the Player's own track so that the
-- Player's refuelling-probe tip starts cfg.start_behind metres behind the chosen basket; for the two-aircraft test an AI AMX_M wingman (an own flight, B1 AI descriptor)
-- is spawned behind the other basket (cfg.wing_spawn_s) with the standard enroute task "Refueling" and goes to the tanker by itself. The script only reads and logs the world: the
-- simulator's own REFUELING / REFUELING_STOP events (with the geometry at that very instant), the fuel of every unit and the probe-tip / basket geometry at 1 Hz.
-- Frames: mission x = north, y = up, z = east; a unit's position matrix has x = forward, y = up, z = right. Left basket = negative right-coordinate.
local cfg = QA9.cfg
local PRESETS = {
    T1R = {side = "right"},                                   -- Player alone, right basket
    T1L = {side = "left"},                                    -- Player alone, left basket
    T1RL = {side = "right"},                                  -- R4: Player alone, aims at the right basket first and moves to the left one after the first miss (export.lua)
    T2 = {side = "right", wing = true, wing_side = "left"},   -- AI wingman on the left basket, Player on the right one
    T2L = {side = "left", wing = true, wing_side = "right"},  -- the mirror image
    CTRLR = {side = "right", wing = true, wing_side = "right"},  -- R4 control: the Player stays out (no call); ONE AI receiver starts behind the right basket
    CTRLL = {side = "left", wing = true, wing_side = "left"},    -- R4 control: the same behind the left basket
}
local preset = PRESETS[cfg.preset or "T1R"]
if not preset then QA9.log("CONFIG_ERROR", "unknown preset", tostring(cfg.preset)); return "BAD_PRESET" end
local TANKERS = {
    KC390 = {type = "KC-390", fuel = 20000, callsign = {[1] = 1, [2] = 1, [3] = 1, name = "Texaco11"}, onboard = "101",
        baskets = {left = {-31.000, -7.113588, -14.044853}, right = {-31.000, -7.113590, 13.951383}}},
    KC130 = {type = "KC130", fuel = 25000, callsign = {[1] = 1, [2] = 1, [3] = 1, name = "Texaco11"}, onboard = "101",
        baskets = {left = {-28.338, -3.153, -13.884}, right = {-28.338, -3.153, 13.913}}},
    KC135MPRS = {type = "KC135MPRS", fuel = 60000, callsign = {[1] = 1, [2] = 1, [3] = 1, name = "Texaco11"}, onboard = "101",
        baskets = {left = {-34.535, -4.026, -18.837}, right = {-34.535, -4.026, 18.806}}},
    -- one hose, 3.86 m left of the centre line (descriptor of "S-3B Tanker"): both sides name the same point
    S3B = {type = "S-3B Tanker", fuel = 5000, callsign = {[1] = 1, [2] = 1, [3] = 1, name = "Texaco11"}, onboard = "101",
        baskets = {left = {-16.04, -1.7497, -3.86}, right = {-16.04, -1.7497, -3.86}}},
    -- wing pods (the left one is the point of the owner's earlier native pilot test; the right one is its mirror - not read from a descriptor)
    IL78M = {type = "IL-78M", fuel = 60000, callsign = {[1] = 1, [2] = 1, [3] = 1, name = "Texaco11"}, onboard = "101",
        baskets = {left = {-29.85, -2.31, -16.14}, right = {-29.85, -2.31, 16.14}}},
}
-- Receivers the AI "wingman" may be (the unit type, its country, its receptacle point in the body frame and what the group needs to go to the tanker by itself).
local RECEIVERS = {
    AMX_M = {type = "AMX_M", country = country.id.FRANCE, tip = {5.487, 0.765, 0.765}, onboard = "012"},
    FA18C = {type = "FA-18C_hornet", country = country.id.USA, tip = {6.731, 0.825, 0.492}, onboard = "012"},
}
local rx_def = RECEIVERS[cfg.wing_type or "AMX_M"]
if not rx_def then QA9.log("CONFIG_ERROR", "unknown wing_type", tostring(cfg.wing_type)); return "BAD_WING_TYPE" end
local tk = TANKERS[cfg.tanker or "KC130"]
if not tk then QA9.log("CONFIG_ERROR", "unknown tanker", tostring(cfg.tanker)); return "BAD_TANKER" end
local TIP = cfg.tip or {5.487, 0.765, 0.765}
local TANKER_NAME, TANKER_GROUP = "R3 Tanker", "R3 Tanker Group"
local WING_NAME, WING_GROUP = "R3 Wing", "R3 Wing Group"
local speed = cfg.speed or 150
local start_behind = cfg.start_behind or 100
-- The AMX radios start on 127.500 AM (AMXRADIO_TUNE COM1/COM2 in dcs.log). The radio menu tunes the transmitter to the tanker only when the native menu key put the intercom in
-- auto mode; the tanker listens on cfg.tanker_mhz so the Player's call is heard either way (251 = the owner's native runs, which needed that tuning).
local tanker_mhz = cfg.tanker_mhz or 127.5
local tanker_pitch = math.rad(cfg.tanker_pitch_deg or 3.7)       -- level KC130 at 150 m/s measured in K4: 3.74 deg
local player = QA9.player()
if not player then QA9.log("NO_PLAYER"); return "NO_PLAYER" end
local PLAYER_NAME = player:getName()
local function f1(x) return string.format("%.1f", x) end
local function f2(x) return string.format("%.2f", x) end
local function f4(x) return string.format("%.4f", x) end

-- Geometry ------------------------------------------------------------------------------------------------------------------------
local function to_frame(pos, point)
    local dx, dy, dz = point.x - pos.p.x, point.y - pos.p.y, point.z - pos.p.z
    return dx * pos.x.x + dy * pos.x.y + dz * pos.x.z, dx * pos.y.x + dy * pos.y.y + dz * pos.y.z, dx * pos.z.x + dy * pos.z.y + dz * pos.z.z
end
local function body_point(pos, offset)
    return {x = pos.p.x + offset[1] * pos.x.x + offset[2] * pos.y.x + offset[3] * pos.z.x,
        y = pos.p.y + offset[1] * pos.x.y + offset[2] * pos.y.y + offset[3] * pos.z.y,
        z = pos.p.z + offset[1] * pos.x.z + offset[2] * pos.y.z + offset[3] * pos.z.z}
end
-- The unit's CG and receptacle tip in the tanker frame (forward, up, right) and the tip's distance to each basket (the AI receiver has its own receptacle point).
local function geometry(name)
    local tanker, unit = Unit.getByName(TANKER_NAME), Unit.getByName(name)
    if not (tanker and unit and tanker:isExist() and unit:isExist()) then return nil end
    local tp, up = tanker:getPosition(), unit:getPosition()
    local cf, cu, cr = to_frame(tp, up.p)
    local tf, tu, tr = to_frame(tp, body_point(up, name == WING_NAME and rx_def.tip or TIP))
    local function distance(b) local a, c, d = tf - b[1], tu - b[2], tr - b[3]; return math.sqrt(a * a + c * c + d * d) end
    return {cf = cf, cu = cu, cr = cr, tf = tf, tu = tu, tr = tr, dl = distance(tk.baskets.left), dr = distance(tk.baskets.right)}
end
local function geometry_text(g)
    if not g then return "nogeo" end
    return table.concat({f4(g.cf), f4(g.cu), f4(g.cr), f4(g.tf), f4(g.tu), f4(g.tr), f4(g.dl), f4(g.dr)}, "|")
end
local function fuel_of(unit)
    local ok, value = pcall(function() return unit:getFuel() end)
    return ok and tonumber(value) or -1
end

-- R4: the tanker's hose state. The exterior model of the KC-130 animates the LEFT hose with draw argument 42 (0 stowed .. 1 out; swing 43/44) and the RIGHT hose with 71 (swing 47/48);
-- argument 81 is the visibility of both extension tubes (read from kc-130_lod0.edm). The scan reads a range of draw arguments of the tanker once per cfg.arg_scan_s and logs the changes.
local HOSE_ARGS = {42, 71, 43, 44, 47, 48, 81, 174, 175, 900, 901, 902, 903, 904}
local arg_state, arg_error, arg_first = {}, nil, true
local function hose_text(unit)
    local parts = {}
    for _, n in ipairs(HOSE_ARGS) do
        local ok, v = pcall(function() return unit:getDrawArgumentValue(n) end)
        parts[#parts + 1] = n .. "=" .. (ok and tonumber(v) and f4(v) or "ERR")
    end
    return table.concat(parts, ",")
end
local function scan_args(now)
    local tanker = Unit.getByName(TANKER_NAME)
    if not (tanker and tanker:isExist()) or arg_error then return end
    local changes, first, last = {}, cfg.arg_first or 0, cfg.arg_last or 200
    if cfg.log_all_args then
        local values={}
        for n=0,1300 do values[#values+1]=string.format("%d=%.3f",n,tanker:getDrawArgumentValue(n)) end
        for first=1,#values,64 do
            QA9.log("TANKER_ALL_ARGS","life="..tostring(tanker:getLife()),table.concat(values,",",first,math.min(first+63,#values)))
        end
    end
    for n = first, last do
        local ok, v = pcall(function() return tanker:getDrawArgumentValue(n) end)
        if not ok then arg_error = tostring(v); QA9.log("ARG_API_ERROR", arg_error); return end
        v = tonumber(v)
        if v then
            local old = arg_state[n]
            if old == nil then
                if arg_first == false or math.abs(v) > 0.001 then changes[#changes + 1] = n .. "=" .. f2(v); arg_state[n] = v else arg_state[n] = v end
            elseif math.abs(v - old) >= (cfg.arg_delta or 0.02) then
                changes[#changes + 1] = n .. "=" .. f2(v); arg_state[n] = v
            end
        end
    end
    arg_first = false
    if #changes > 0 then QA9.log("ARGS", #changes, table.concat(changes, ",")) end
end

-- Spawn ------------------------------------------------------------------------------------------------------------------------------
-- The harness' control-direction calibration leaves the Player a degree or so off its first heading, so the tanker is not placed at the start: it is spawned at
-- cfg.spawn_at_s on the Player's actual ground track, at its actual speed and level with its probe tip, start_behind metres ahead of the chosen basket.
local wing_group, spawned_at, wing_spawned_at, spawn_state = nil, nil, nil, nil
local function air_group(spec)
    local function point(x, y, first)
        local tasks = {}
        if first then for _, t in ipairs(spec.first_tasks or {}) do tasks[#tasks + 1] = t end end
        return {alt = spec.alt, action = "Turning Point", alt_type = "BARO", speed = spec.speed, type = "Turning Point", ETA = 0, ETA_locked = first, x = x, y = y,
            name = "", formation_template = "", speed_locked = true, task = {id = "ComboTask", params = {tasks = tasks}}}
    end
    local far_x, far_y = spec.x + math.cos(spec.heading) * 150000, spec.y + math.sin(spec.heading) * 150000
    return {modulation = 0, tasks = {}, radioSet = true, task = spec.group_task, uncontrolled = false, hidden = false, communication = spec.communication,
        start_time = 0, frequency = spec.frequency, x = spec.x, y = spec.y, name = spec.group_name,
        route = {points = {point(spec.x, spec.y, true), point(far_x, far_y, false)}},
        units = {{alt = spec.alt, alt_type = "BARO", heading = spec.heading, psi = -spec.heading, type = spec.type, name = spec.name, x = spec.x, y = spec.y,
            speed = spec.speed, skill = spec.skill or "High", payload = spec.payload, callsign = spec.callsign, onboard_num = spec.onboard}}}
end

local function spawn_all(now)
    if cfg.reference_tanker then spawned_at=now;QA9.log("REFERENCE_TANKER",TANKER_NAME);return end
    local pu = QA9.player()
    if not pu then QA9.log("SPAWN_ABORT", "no player"); return end
    local pp, pos, vel = pu:getPoint(), pu:getPosition(), pu:getVelocity()
    -- heading = the ground track (velocity direction), not the nose
    local fx, fz = vel.x, vel.z
    local flen = math.sqrt(fx * fx + fz * fz)
    if flen < 30 then fx, fz, flen = pos.x.x, pos.x.z, math.sqrt(pos.x.x ^ 2 + pos.x.z ^ 2) end
    fx, fz = fx / flen, fz / flen
    local rx, rz = -fz, fx
    local heading = math.atan2(fz, fx)
    local player_pitch = math.asin(math.max(-1, math.min(1, pos.x.y)))
    local tanker_speed = cfg.speed or math.sqrt(vel.x * vel.x + vel.y * vel.y + vel.z * vel.z)
    QA9.log("PLAYER", pu:getTypeName(), PLAYER_NAME, f1(pp.x), f1(pp.y), f1(pp.z), "heading_deg=" .. f1(math.deg(heading)), "nose_deg=" .. f1(math.deg(math.atan2(pos.x.z, pos.x.x))),
        "pitch_deg=" .. f1(math.deg(player_pitch)), "speed=" .. f1(tanker_speed), "preset=" .. tostring(cfg.preset or "T1R"), "tanker=" .. tk.type, "tip=" .. table.concat(TIP, ","))
    local function offset_xy(forward, right) return pp.x + fx * forward + rx * right, pp.z + fz * forward + rz * right end
    -- The chosen basket line is level with the Player's probe tip.
    local basket = tk.baskets[preset.side]
    local tx, ty = offset_xy((TIP[1] - basket[1]) + start_behind, TIP[3] - basket[3])
    local tip_up = TIP[1] * math.sin(player_pitch) + TIP[2] * math.cos(player_pitch)
    local line_up = basket[1] * math.sin(tanker_pitch) + basket[2] * math.cos(tanker_pitch) - start_behind * math.sin(tanker_pitch)
    local tanker_alt = pp.y + tip_up - line_up
    local ok_t, err_t = pcall(coalition.addGroup, country.id.USA, Group.Category.AIRPLANE, air_group({
        type = tk.type, name = TANKER_NAME, group_name = TANKER_GROUP, group_task = "Refueling", x = tx, y = ty, heading = heading, alt = tanker_alt, speed = tanker_speed,
        communication = true, frequency = tanker_mhz, callsign = tk.callsign, onboard = tk.onboard,
        payload = {pylons = {}, fuel = cfg.tanker_fuel or tk.fuel, flare = 60, chaff = 120, gun = 100},
        first_tasks = {{enabled = true, auto = true, id = "Tanker", number = 1, params = {}},
            {enabled = true, auto = true, id = "WrappedAction", number = 2, params = {action = {id = "SetFrequency", params = {power = 10, modulation = 0, frequency = tanker_mhz * 1000000}}}}}}))
    QA9.log("SPAWN_TANKER", tostring(ok_t), tostring(err_t), f1(tx), f1(tanker_alt), f1(ty), "side=" .. preset.side, "start_behind=" .. start_behind,
        "alt_above_player=" .. f1(tanker_alt - pp.y), "speed=" .. f1(tanker_speed), "mhz=" .. tanker_mhz)
    spawned_at = now
    spawn_state = {fx = fx, fz = fz, rx = rx, rz = rz, heading = heading, speed = tanker_speed, tip_up = tip_up}
end

-- The AI wingman (an own flight, France, B1 AI descriptor) is spawned cfg.wing_spawn_s into the mission, behind the other basket of the tanker as it is by then, with the
-- standard enroute task Refueling in its first waypoint (the A-4E-C control receiver of the owner's native runs worked that way): it goes to the tanker by itself because
-- its fuel is below its bingo. A pushTask(Refueling) on an idle group did nothing (flight R3a: it held formation for 250 s), and RTB_ON_BINGO=false is not touched.
local function spawn_wing(now)
    local tanker = Unit.getByName(TANKER_NAME)
    if not (tanker and tanker:isExist() and spawn_state) then QA9.log("SPAWN_WING_ABORT", "no tanker"); return end
    local tpos, tvel = tanker:getPosition(), tanker:getVelocity()
    local fx, fz = tvel.x, tvel.z
    local flen = math.sqrt(fx * fx + fz * fz)
    fx, fz = fx / flen, fz / flen
    local rx, rz = -fz, fx
    local heading = math.atan2(fz, fx)
    local tpitch = math.asin(math.max(-1, math.min(1, tpos.x.y)))
    local wb = tk.baskets[preset.wing_side]
    local wing_behind = cfg.wing_behind or 150
    local wf, wr = (wb[1] - rx_def.tip[1]) - wing_behind, wb[3] - rx_def.tip[3]
    local wx, wy = tpos.p.x + fx * wf + rx * wr, tpos.p.z + fz * wf + rz * wr
    local wing_line_up = wb[1] * math.sin(tpitch) + wb[2] * math.cos(tpitch) - wing_behind * math.sin(tpitch)
    local wing_alt = tpos.p.y + wing_line_up - spawn_state.tip_up
    local wing_speed = math.sqrt(tvel.x * tvel.x + tvel.y * tvel.y + tvel.z * tvel.z)
    local ok_w, err_w = pcall(coalition.addGroup, rx_def.country, Group.Category.AIRPLANE, air_group({
        type = rx_def.type, name = WING_NAME, group_name = WING_GROUP, group_task = "CAP", x = wx, y = wy, heading = heading, alt = wing_alt, speed = wing_speed,
        communication = true, frequency = 305, skill = cfg.wing_skill or "High", onboard = rx_def.onboard,
        payload = {pylons = {}, fuel = cfg.wing_fuel_kg or 250, flare = 0, chaff = 0, gun = 100},
        first_tasks = {{enabled = true, auto = false, id = "Refueling", number = 1, params = {}}}}))
    QA9.log("SPAWN_WING", tostring(ok_w), tostring(err_w), f1(wx), f1(wing_alt), f1(wy), "side=" .. preset.wing_side, "behind=" .. wing_behind, "type=" .. rx_def.type,
        "fuel_kg=" .. tostring(cfg.wing_fuel_kg or 250), "speed=" .. f1(wing_speed), "task=enroute:Refueling")
    wing_group = true
    wing_spawned_at = now
end
QA9.log("PLAYER_PRE", player:getTypeName(), PLAYER_NAME, "spawn_at_s=" .. tostring(cfg.spawn_at_s or 20), "wing_spawn_s=" .. tostring(preset.wing and (cfg.wing_spawn_s or 85) or "none"))

local function set_option(controller, id, value)
    local ok, err = pcall(function() controller:setOption(id, value) end)
    if not ok then QA9.log("OPTION_FAIL", tostring(id), tostring(value), tostring(err)) end
end
timer.scheduleFunction(function(_, now)
    QA9.safe("spawn", spawn_all, now)
    return nil
end, nil, cfg.spawn_at_s or 20)
if preset.wing then
    timer.scheduleFunction(function(_, now)
        QA9.safe("spawn_wing", spawn_wing, now)
        return nil
    end, nil, cfg.wing_spawn_s or 85)
end
local function group_options(name, now)
    local group = Group.getByName(name)
    if not group then QA9.log("GROUP_MISSING", name); return end
    local air = AI.Option.Air
    local controller = group:getController()
    set_option(controller, air.id.ROE, air.val.ROE.WEAPON_HOLD)
    set_option(controller, air.id.REACTION_ON_THREAT, air.val.REACTION_ON_THREAT.NO_REACTION)
    QA9.log("GROUP_OPTIONS", name, "units=" .. group:getSize())
end
timer.scheduleFunction(function(_, now) QA9.safe("options", group_options, TANKER_GROUP, now); return nil end, nil, (cfg.spawn_at_s or 20) + 1.5)
if preset.wing then
    timer.scheduleFunction(function(_, now) QA9.safe("options_wing", group_options, WING_GROUP, now); return nil end, nil, (cfg.wing_spawn_s or 85) + 1.5)
end

-- Witnesses ------------------------------------------------------------------------------------------------------------------------
local EVENTS = {[3] = "TAKEOFF", [4] = "LAND", [5] = "CRASH", [6] = "EJECTION", [7] = "REFUELING", [8] = "DEAD", [9] = "PILOT_DEAD", [14] = "REFUELING_STOP",
    [28] = "KILL", [33] = "DISCARD_CHAIR_AFTER_EJECTION"}
local handler = {}
function handler:onEvent(event)
    pcall(function()
        local name = EVENTS[event.id]
        if not name then return end
        local initiator = event.initiator
        local iname = initiator and initiator.getName and initiator:getName() or "nil"
        local itype = initiator and initiator.getTypeName and initiator:getTypeName() or "nil"
        if event.id == 7 or event.id == 14 then
            local fuel = initiator and fuel_of(initiator) or -1
            local tanker = Unit.getByName(TANKER_NAME)
            QA9.log("REFUEL_EVT", event.id, iname, itype, "name=" .. name, "event_time=" .. f2(event.time or -1), "fuel=" .. f4(fuel),
                "tanker_fuel=" .. f4(tanker and fuel_of(tanker) or -1), geometry_text(geometry(iname)), "hose=" .. (tanker and hose_text(tanker) or "nil"))
        else
            QA9.log("EVENT", event.id, name, iname, itype)
        end
    end)
end
world.addEventHandler(handler)

local described = false
local function describe_once()
    if described or not spawned_at or not Unit.getByName(TANKER_NAME) then return end
    described = true
    local names = {TANKER_NAME, PLAYER_NAME}
    if wing_group then names[#names + 1] = WING_NAME end
    for _, name in ipairs(names) do
        local unit = Unit.getByName(name)
        if unit then
            local ok, desc = pcall(function() return unit:getDesc() end)
            local parts = {}
            if ok and type(desc) == "table" then
                for key, value in pairs(desc) do
                    if type(value) ~= "table" and type(value) ~= "function" then parts[#parts + 1] = tostring(key) .. "=" .. tostring(value) end
                end
                table.sort(parts)
            end
            QA9.log("DESC", name, unit:getTypeName(), table.concat(parts, "|"))
        end
    end
    for label, service in pairs({TANKER = coalition.service.TANKER}) do
        local ok, providers = pcall(function() return coalition.getServiceProviders(coalition.side.BLUE, service) end)
        local names2 = {}
        for _, unit in ipairs(ok and providers or {}) do names2[#names2 + 1] = unit:getName() end
        QA9.log("PROVIDERS", label, #names2, table.concat(names2, ","))
    end
end

-- 1 Hz report ------------------------------------------------------------------------------------------------------------------------
timer.scheduleFunction(function(_, now)
    QA9.safe("report", function()
        describe_once()
        local tanker = Unit.getByName(TANKER_NAME)
        if tanker and tanker:isExist() then
            local tpos, v = tanker:getPosition(), tanker:getVelocity()
            local tp = tpos.p
            QA9.log("TK", f1(tp.x), f1(tp.y), f1(tp.z), "speed=" .. f1(math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)), "pitch_deg=" .. f2(math.deg(math.asin(math.max(-1, math.min(1, tpos.x.y))))),
                "fuel=" .. f4(fuel_of(tanker)), "life=" .. tostring(tanker:getLife()), "hose=" .. hose_text(tanker))
        else
            QA9.log("TK", "absent")
        end
        local names = {PLAYER_NAME}
        if wing_group then names[#names + 1] = WING_NAME end
        for _, name in ipairs(names) do
            local unit = Unit.getByName(name)
            if unit and unit:isExist() then
                local p, v = unit:getPoint(), unit:getVelocity()
                QA9.log("GEO", name, "fuel=" .. f4(fuel_of(unit)), "speed=" .. f1(math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)), "alt=" .. f1(p.y), geometry_text(geometry(name)))
            else
                QA9.log("GEO", name, "absent")
            end
        end
    end)
    return now + (cfg.report_s or 1)
end, nil, timer.getTime() + 1)
-- R4: draw-argument scan of the tanker (changes only), 2 Hz.
timer.scheduleFunction(function(_, now)
    QA9.safe("scan_args", scan_args, now)
    return now + (cfg.arg_scan_s or 0.5)
end, nil, timer.getTime() + 1.3)

return "REVO_SERVER_OK preset=" .. tostring(cfg.preset or "T1R") .. " tanker=" .. tk.type .. " spawn_at_s=" .. tostring(cfg.spawn_at_s or 20)
