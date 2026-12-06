-- QA9 functional in-game harness: shared core (isolated DCS.AMX-RefSuite-* profile ONLY, never part of the AMX package).
-- Loaded by the suite's Scripts/Export.lua with dofile. Same scope guard, output files (Logs/p4-probe.jsonl, Logs/p4-done.txt) and public router
-- (device 60 performClickableAction) as the P4 probe / QA9 sweep, plus: engine "truth" readers, full cockpit parameter and indication dumps, a flight
-- controller with altitude / pitch / raw modes (port of the P1 reference suite), parameter injection, screenshot requests and per-step coroutines.
local lfs = require("lfs")
local C = {}
local directory = lfs.writedir():gsub("\\", "/"):gsub("/+$", "")
C.directory = directory
local config = dofile(directory .. "/Scripts/p4-config.lua")
assert(config.schema == "AMX_P4_PROBE_1" and config.profile == directory:match("([^/]+)$")
    and ((config.aircraft == "AMX_M" and config.profile:match("^DCS%.AMX%-KC390Revo%-[%w_-]+$"))
        or (config.aircraft ~= "AMX_M" and config.profile:match("^DCS%.KC390%-RefSuite%-[%w_-]+$"))), "Invalid QA9 functional scope")
assert(config.aircraft == "AMX_M" or config.control == true, "QA9 functional harness is AMX_M only (control runs must be flagged)")
C.config = config
C.opts = config.opts or {}
C.air = (config.start == "air")

local output
local row_count, done, done_marker, failure = 0, false, false, nil
local handles = {}
local test_t0, co = nil, nil
C.rows = 0

function C.finite(x) return type(x) == "number" and x == x and math.abs(x) < math.huge end
local finite = C.finite
local function clamp(x, a, b) if x < a then return a elseif x > b then return b end return x end
C.clamp = clamp
local function quote(s)
    return '"' .. tostring(s):gsub('[%z\1-\31\\"]', function(c)
        if c == '"' then return '\\"' elseif c == '\\' then return '\\\\' end
        return string.format('\\u%04x', string.byte(c))
    end) .. '"'
end
local function json(value)
    local kind = type(value)
    if kind == "string" then return quote(value) end
    if kind == "boolean" then return tostring(value) end
    if kind == "number" then if finite(value) then return string.format("%.9g", value) end return "null" end
    if kind ~= "table" then return "null" end
    local is_arr = (#value > 0)
    if is_arr then
        for k in pairs(value) do
            if type(k) ~= "number" or k < 1 or k > #value or k % 1 ~= 0 then is_arr = false; break end
        end
    end
    if is_arr then
        local out = {}
        for i = 1, #value do out[i] = json(value[i]) end
        return "[" .. table.concat(out, ",") .. "]"
    end
    local keys, out = {}, {}
    for k in pairs(value) do keys[#keys + 1] = tostring(k) end
    table.sort(keys)
    for _, k in ipairs(keys) do
        local v = value[k]
        if v == nil then v = value[tonumber(k)] end
        out[#out + 1] = quote(k) .. ":" .. json(v)
    end
    return "{" .. table.concat(out, ",") .. "}"
end
C.json = json
function C.write(row)
    row_count = row_count + 1; C.rows = row_count
    if output then output:write(json(row), "\n"); output:flush() end
end
local write = C.write
local function call(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a, b, c = pcall(fn, ...)
    if ok then return a, b, c end
end
C.call = call
function C.param(name)
    if type(name) ~= "string" or name == "" then return nil end
    local h = handles[name]
    if h == nil then h = call(get_param_handle, name) or false; handles[name] = h end
    if h then return call(h.get, h) end
end
function C.setparam(name, value)
    local h = handles[name]
    if h == nil then h = call(get_param_handle, name) or false; handles[name] = h end
    if h then return call(h.set, h, value) end
end
function C.model_time() local t = call(LoGetModelTime); if finite(t) then return t end end
local model_time = C.model_time
function C.logline(text)
    pcall(function() if log and log.write and log.INFO then log.write("AMX_QA9", log.INFO, text) end end)
end

-- ===== module catalog and the public router (device 60) =====
local catalog_cache
function C.catalog()
    if not catalog_cache then
        catalog_cache = dofile(directory .. "/Mods/aircraft/AMX/Cockpit/Scripts/Controls/data.lua")
        assert(type(catalog_cache) == "table" and catalog_cache.schema == "AMX_CONTROLS_1", "Unsupported AMX catalog")
        catalog_cache.by_name = {}
        for _, c in ipairs(catalog_cache.controls) do catalog_cache.by_name[c.name] = c end
    end
    return catalog_cache
end
function C.perform(id, value)
    local device = call(GetDevice, C.catalog().device)
    if not device or type(device.performClickableAction) ~= "function" then return false, "NO_DEVICE" end
    local ok, result = pcall(device.performClickableAction, device, id, value, true)
    return ok and result ~= false, ok and result or tostring(result)
end

-- ===== waiting (model time) =====
function C.wait(seconds)
    local target = (model_time() or 0) + seconds
    while (model_time() or 0) < target do coroutine.yield() end
end
-- Waits until cond() is truthy or timeout; returns the elapsed model time or nil on timeout.
function C.wait_until(cond, timeout, step)
    local t0 = model_time() or 0
    step = step or 0.2
    while true do
        if cond() then return (model_time() or 0) - t0 end
        if (model_time() or 0) - t0 >= timeout then return nil end
        C.wait(step)
    end
end

-- Click a control by catalog name. Buttons are pressed and released; set/axis controls get the value. Logged as an ACT row.
function C.click(name, value, hold_s)
    local spec = C.catalog().by_name[name]
    if not spec then write({kind = "ACT", name = name, ok = false, result = "NO_SUCH_CONTROL", t = model_time()}); return false end
    local before = spec.feedback and C.param(spec.feedback) or nil
    C.logline(string.format("CLICK|%s|%s", name, tostring(value)))
    local ok, result = C.perform(spec.id, value)
    local row = {kind = "ACT", name = name, id = spec.id, value = value, ok = ok, result = result ~= nil and tostring(result) or nil, before = before, t = model_time()}
    if spec.kind == "button" or spec.kind == "momentary" then
        C.wait(hold_s or 0.2)
        C.perform(spec.id, 0)
        C.wait(0.3)
    else
        C.wait(0.35)
    end
    row.after = spec.feedback and C.param(spec.feedback) or nil
    write(row)
    return ok
end

-- ===== engine truth =====
-- Every Export-API reading the instruments can be compared against, plus every no-argument getter of get_base_data() (sensor data).
function C.truth()
    local t = {t = model_time()}
    t.ias = call(LoGetIndicatedAirSpeed); t.tas = call(LoGetTrueAirSpeed); t.mach = call(LoGetMachNumber)
    t.alt_asl = call(LoGetAltitudeAboveSeaLevel); t.alt_agl = call(LoGetAltitudeAboveGroundLevel); t.radalt = call(LoGetRadarAltimeter)
    t.vs = call(LoGetVerticalVelocity); t.aoa = call(LoGetAngleOfAttack); t.baro_pa = call(LoGetBasicAtmospherePressure)
    local pitch, bank, yaw = call(LoGetADIPitchBankYaw)
    t.pitch, t.bank, t.yaw = pitch, bank, yaw
    t.mag_yaw = call(LoGetMagneticYaw)
    local acc = call(LoGetAccelerationUnits)
    if type(acc) == "table" then t.g = acc.y; t.gx = acc.x; t.gz = acc.z end
    local eng = call(LoGetEngineInfo)
    if type(eng) == "table" then
        if type(eng.RPM) == "table" then t.rpm = eng.RPM.left end
        if type(eng.fuel_internal) == "number" then t.fuel_internal = eng.fuel_internal end
        if type(eng.Temperature) == "table" then t.egt = eng.Temperature.left end
        if type(eng.EngineStart) == "table" then t.engine_start = eng.EngineStart.left end
    end
    local sd = call(LoGetSelfData)
    if type(sd) == "table" then
        t.heading = sd.Heading
        if type(sd.Position) == "table" then t.x, t.y, t.z = sd.Position.x, sd.Position.y, sd.Position.z; t.lat, t.lon, t.alt_p = sd.Position.lat, sd.Position.lon, sd.Position.alt end
        t.pitch_sd, t.bank_sd = sd.Pitch, sd.Bank
    end
    local base = {}
    local sensor = call(get_base_data)
    if type(sensor) == "table" then
        for name, fn in pairs(sensor) do
            if type(name) == "string" and type(fn) == "function" and name:match("^get") then
                local v = call(fn)
                if finite(v) then base[name] = v end
            end
        end
    end
    t.base = base
    return t
end

-- ===== cockpit parameters and indications =====
function C.params()
    local values, count = {}, 0
    local blob = call(list_cockpit_params)
    if type(blob) == "string" then
        for name, value in blob:gmatch("([^:\r\n]+):([^\r\n]*)") do
            local key = name:match("^%s*(.-)%s*$")
            if key ~= "" then values[key] = tonumber(value) or value; count = count + 1 end
        end
    end
    return values, count
end
function C.dump_params(tag)
    local values, count = C.params()
    write({kind = "PARAMS", tag = tag, t = model_time(), n = count, p = values})
    return values
end
-- Cockpit parameters whose name matches one of the Lua patterns (each anchored at the start of the name), written as a PARAMS row.
function C.dump_params_subset(tag, patterns)
    local values, count = C.params()
    local subset, kept = {}, 0
    for name, value in pairs(values) do
        for _, pattern in ipairs(patterns) do
            if name:match("^" .. pattern) then subset[name] = value; kept = kept + 1; break end
        end
    end
    write({kind = "PARAMS", tag = tag, t = model_time(), n = count, kept = kept, p = subset})
    return subset
end
function C.indications(first, last)
    local out = {}
    for i = first or 0, last or 11 do
        local text = call(list_indication, i)
        if type(text) == "string" then
            if #text > 6000 then text = text:sub(1, 6000) end
            out[tostring(i)] = text
        end
    end
    return out
end
function C.dump_indications(tag, first, last)
    local out = C.indications(first, last)
    write({kind = "IND", tag = tag, t = model_time(), i = out})
    return out
end
function C.truth_row(tag)
    local t = C.truth()
    t.kind = "TRUTH"; t.tag = tag
    write(t)
    return t
end
function C.check(id, ok, detail)
    local row = {kind = "CHECK", id = id, ok = ok and true or false, t = model_time()}
    if type(detail) == "table" then for k, v in pairs(detail) do row[k] = v end elseif detail ~= nil then row.detail = tostring(detail) end
    write(row)
    C.logline(string.format("CHECK|%s|%s", id, ok and "PASS" or "FAIL"))
    return ok
end
function C.mark(name, extra)
    local row = {kind = "MARK", name = name, t = model_time()}
    if type(extra) == "table" then for k, v in pairs(extra) do row[k] = v end end
    write(row)
end
-- Screenshot request: the runner (outside DCS) captures the DCS window and appends an acknowledgement line.
local shot_no = 0
function C.shot(name)
    shot_no = shot_no + 1
    local safe = tostring(name):gsub("[^%w_-]", "_")
    local f = io.open(directory .. "/Logs/qa9-shot-req.txt", "ab")
    if f then f:write(string.format("%d|%s\n", shot_no, safe)); f:close() end
    write({kind = "SHOT", n = shot_no, name = name, t = model_time()})
    C.wait(1.2)
end

-- One step = one coroutine, so an error (or a yield inside a pcall-protected callee) stays local to the step.
function C.step(name, fn, ...)
    C.mark("STEP_BEGIN", {step = name})
    local cc = coroutine.create(fn)
    local ok, err = coroutine.resume(cc, ...)
    while ok and coroutine.status(cc) ~= "dead" do
        coroutine.yield()
        ok, err = coroutine.resume(cc)
    end
    if not ok then
        write({kind = "STEP_ERROR", step = name, error = tostring(err), t = model_time()})
        C.logline("STEP_ERROR|" .. name .. "|" .. tostring(err))
    end
    C.mark("STEP_END", {step = name, ok = ok})
    return ok
end

-- ===== flight controller (AirStart): port of the P1 reference suite, as in the QA9 sweep =====
-- Modes: "ALT" holds C.target.alt (latched when nil), "PITCH" holds C.target.pitch (rad), "RAW" applies C.raw.{pitch,roll,thr}.
-- Throttle command -1 = maximum, +1 = idle. C.target.tas is the speed held by the throttle in ALT/PITCH modes (nil = full thrust in PITCH mode).
C.target = {alt = nil, tas = 135, bank = 0, pitch = 0}
C.mode = "ALT"
C.raw = {pitch = 0, roll = 0, thr = -0.2}
local sign = {pitch = 1, roll = 1}
C.sign = sign
local sign_ok = {pitch = false, roll = false}
local cal = {step = 0, start = 0, rates = {}}
local filt = {pitch = nil, bank = nil, yaw = nil, t = nil, q = 0, p = 0, r = 0}
local hold = {theta_t = nil, roll_i = 0, thr_i = C.opts.helicopter and 0.3 or -0.2, thr = C.opts.helicopter and 0.3 or -0.2, latched_alt = nil}
C.flight = {phase = "SPAWN_WAIT", ready = false, last_t = -1, settle_from = nil, state = nil, cmd = {pitch = 0, roll = 0, thr = -0.2}}
local flight = C.flight
local AIR_SETTLE_S = 8

local function air_command(id, value)
    if type(LoSetCommand) == "function" and finite(value) then LoSetCommand(id, value) end
end
local function air_apply(c)
    air_command(2001, c.pitch); air_command(2002, c.roll); air_command(2003, c.rudder or 0); air_command(2004, c.thr)
end
local function update_rates(state)
    if filt.t and state.t > filt.t + 1e-6 then
        local dt = state.t - filt.t
        local function diff(new, old, wrap)
            local d = new - old
            if wrap then while d > math.pi do d = d - 2 * math.pi end while d < -math.pi do d = d + 2 * math.pi end end
            return d / dt
        end
        local alpha = 0.5
        filt.q = filt.q + alpha * (diff(state.pitch, filt.pitch) - filt.q)
        filt.p = filt.p + alpha * (diff(state.bank, filt.bank, true) - filt.p)
        filt.r = filt.r + alpha * (diff(state.yaw, filt.yaw, true) - filt.r)
    end
    filt.pitch, filt.bank, filt.yaw, filt.t = state.pitch, state.bank, state.yaw, state.t
    state.q, state.p, state.r = filt.q, filt.p, filt.r
end
local function roll_hold_cmd(state, dt, bank_target)
    local err = (bank_target or 0) - state.bank
    while err > math.pi do err = err - 2 * math.pi end
    while err < -math.pi do err = err + 2 * math.pi end
    hold.roll_i = clamp(hold.roll_i + 0.06 * err * dt, -0.25, 0.25)
    return sign.roll * clamp(1.35 * err - 0.38 * state.p + hold.roll_i, -0.75, 0.75)
end
local function alt_pitch_cmd(state, dt, target_alt)
    if hold.theta_t == nil then hold.theta_t = state.pitch end
    local alt_error = target_alt - (state.alt or target_alt)
    local vs_target = clamp(0.035 * alt_error, -6.0, 6.0)
    hold.theta_t = clamp(hold.theta_t + 0.0014 * (vs_target - (state.vs or 0)) * dt, -0.25, 0.38)
    return sign.pitch * clamp(4.0 * (hold.theta_t - state.pitch) - 0.85 * state.q, -0.65, 0.65)
end
local function pitch_hold_cmd(state, target_pitch)
    hold.theta_t = state.pitch                      -- keeps the altitude integrator consistent when ALT mode resumes
    return sign.pitch * clamp(4.0 * (target_pitch - state.pitch) - 0.85 * state.q, -0.7, 0.7)
end
local function speed_throttle_cmd(state, dt, target_speed)
    local speed_error = target_speed - (state.tas or target_speed)
    hold.thr_i = clamp(hold.thr_i - 0.0035 * speed_error * dt, -1, 1)
    hold.thr = clamp(hold.thr_i - 0.065 * speed_error, -1, 1)
    return hold.thr
end
local function read_flight(t)
    local pitch, bank, yaw = call(LoGetADIPitchBankYaw)
    if not (finite(pitch) and finite(bank) and finite(yaw)) then return nil end
    local state = {t = t, pitch = pitch, bank = bank, yaw = yaw, tas = call(LoGetTrueAirSpeed), ias = call(LoGetIndicatedAirSpeed),
        alt = call(LoGetAltitudeAboveSeaLevel)}
    local vs = call(LoGetVerticalVelocity)
    if finite(vs) then
        state.vs = vs
    else
        local velocity = call(LoGetVectorVelocity)
        if type(velocity) == "table" and finite(velocity.y) then state.vs = velocity.y end
    end
    update_rates(state)
    return state
end
-- Returns "FAILED" when the control-direction test is inconclusive.
local function flight_tick(t)
    local state = read_flight(t)
    if not state then return end
    flight.state = state
    local dt = (flight.last_t < 0) and 0.05 or clamp(t - flight.last_t, 1e-3, 0.25)
    flight.last_t = t
    local c
    if flight.phase == "SPAWN_WAIT" then
        c = {pitch = 0, roll = 0, thr = hold.thr}
        if t >= 1.0 then
            flight.phase = "SIGN_CAL"; cal = {step = 0, start = t, rates = {}}
            write({kind = "PHASE", t = t, phase = "SIGN_CAL"})
        end
    elseif flight.phase == "SIGN_CAL" then
        local elapsed = t - cal.start
        local axis = cal.step < 2 and "pitch" or "roll"
        local value = (cal.step % 2 == 0) and 0.08 or -0.08
        c = {pitch = 0, roll = 0, thr = hold.thr}
        if elapsed < 1.0 then
            c[axis] = value
            if elapsed > 0.4 then cal.rates[#cal.rates + 1] = (axis == "pitch") and state.q or state.p end
        else
            local sum, count = 0, #cal.rates
            for _, v in ipairs(cal.rates) do sum = sum + v end
            cal["mean" .. cal.step] = count > 0 and sum / count or 0
            cal.rates = {}
            cal.step = cal.step + 1
            cal.start = t
            if cal.step == 2 then
                local difference = cal.mean0 - cal.mean1
                sign.pitch = difference >= 0 and 1 or -1; sign_ok.pitch = math.abs(difference) > 0.002
                write({kind = "SIGN", t = t, axis = "pitch", difference = difference, sign = sign.pitch, confident = sign_ok.pitch})
            elseif cal.step == 4 then
                local difference = cal.mean2 - cal.mean3
                sign.roll = difference >= 0 and 1 or -1; sign_ok.roll = math.abs(difference) > 0.002
                write({kind = "SIGN", t = t, axis = "roll", difference = difference, sign = sign.roll, confident = sign_ok.roll})
                if not (sign_ok.pitch and sign_ok.roll) then return "FAILED" end
                flight.phase, flight.settle_from, hold.latched_alt = "SETTLE", t, state.alt
                write({kind = "PHASE", t = t, phase = "SETTLE", alt = state.alt, tas = state.tas})
            end
        end
    else
        if C.mode == "RAW" then
            c = {pitch = C.raw.pitch, roll = C.raw.roll, thr = C.raw.thr, rudder = C.raw.rudder}
            hold.theta_t = state.pitch
        elseif C.opts.helicopter then
            local error=(C.target.alt or hold.latched_alt or state.alt)-state.alt
            local vs_target=clamp(0.05*error,-3,3)
            hold.thr_i=clamp(hold.thr_i+0.005*(vs_target-(state.vs or 0))*dt,-1,1)
            hold.theta_t=hold.theta_t or state.pitch
            hold.theta_t=clamp(hold.theta_t-0.0005*((C.target.tas or 70)-state.tas)*dt,-0.3,0.3)
            hold.yaw_t=hold.yaw_t or state.yaw
            local yaw_error=hold.yaw_t-state.yaw
            while yaw_error>math.pi do yaw_error=yaw_error-2*math.pi end
            while yaw_error< -math.pi do yaw_error=yaw_error+2*math.pi end
            c={pitch=sign.pitch*clamp(4*(hold.theta_t-state.pitch)-0.85*state.q,-0.5,0.5),roll=roll_hold_cmd(state,dt,0),thr=clamp(hold.thr_i+0.08*(vs_target-(state.vs or 0)),-1,1),rudder=clamp(1.5*yaw_error-0.5*state.r,-0.5,0.5)}
        elseif C.mode == "PITCH" then
            c = {pitch = pitch_hold_cmd(state, C.target.pitch), roll = roll_hold_cmd(state, dt, C.target.bank),
                thr = C.target.tas and speed_throttle_cmd(state, dt, C.target.tas) or -1}
        else
            c = {pitch = alt_pitch_cmd(state, dt, C.target.alt or hold.latched_alt or state.alt or 0), roll = roll_hold_cmd(state, dt, C.target.bank),
                thr = speed_throttle_cmd(state, dt, C.target.tas or 135)}
        end
        if flight.phase == "SETTLE" and t - flight.settle_from >= AIR_SETTLE_S then
            flight.phase, flight.ready = "HOLD", true
            write({kind = "PHASE", t = t, phase = "HOLD", alt = state.alt, tas = state.tas, ias = state.ias})
        end
    end
    flight.cmd = c
    air_apply(c)
end
function C.latched_alt() return hold.latched_alt end
function C.wait_flight_ready() while not flight.ready do coroutine.yield() end end

-- ===== life cycle =====
function C.finish(reason)
    if reason then failure = reason end
    done = true
    write({kind = "MARK", name = "TEST_END", reason = reason or "COMPLETE", t = model_time()})
end

local main_fn
local lost_since
local last_state_row = -1
local function tick(t)
    local own = call(LoGetSelfData)
    if type(own) ~= "table" then
        if test_t0 then
            lost_since = lost_since or t
            if t - lost_since > (C.opts.ownship_lost_s or 15) then C.finish("OWNSHIP_LOST") end
        end
        return
    end
    lost_since = nil
    if own.Name ~= config.aircraft then
        write({kind = "ERROR", t = t, message = "unexpected ownship " .. tostring(own.Name)})
        failure = "unexpected_ownship"; done = true; return
    end
    if not test_t0 then
        test_t0 = t
        write({kind = "MARK", name = "TEST_START", scenario = config.scenario, suite = config.suite, start = config.start, ownship = own.Name, t = t})
        co = coroutine.create(main_fn)
    end
    if t - test_t0 > (config.max_model_s or 480) then C.finish("MAX_MODEL_TIME"); return end
    if C.air then
        if C.opts.no_controller then
            -- Control runs: the aircraft is left alone (no input sign calibration, no flight controller); the suite only observes.
            flight.ready = true
        elseif flight_tick(t) == "FAILED" then
            write({kind = "ERROR", t = t, message = "control direction test inconclusive (flight not controllable)"})
            failure = "SIGN_CAL_INCONCLUSIVE"; done = true; return
        end
        local s = flight.state
        if s and finite(s.alt) and s.alt < (C.opts.min_alt_m or 800) then C.finish("ALT_ABORT"); return end
    end
    if coroutine.status(co) == "dead" then C.finish(nil); return end
    local ok, err = coroutine.resume(co)
    if not ok then
        write({kind = "ERROR", t = t, message = "suite: " .. tostring(err)})
        failure = tostring(err); done = true; return
    end
    if last_state_row < 0 or t - last_state_row >= 5.0 then
        last_state_row = t
        local s = flight.state
        write({kind = "S", t = t, phase = C.air and flight.phase or nil, alt = s and s.alt or nil, ias = s and s.ias or nil, tas = s and s.tas or nil,
            bank = s and s.bank or nil, pitch = s and s.pitch or nil, vs = s and s.vs or nil, mode = C.air and C.mode or nil})
    end
end

-- Installs the Export callbacks and runs main() as the test coroutine.
function C.run(main)
    main_fn = main
    function LuaExportStart()
        output = assert(io.open(directory .. "/Logs/p4-probe.jsonl", "wb"))
        write({kind = "START", schema = config.schema, scenario = config.scenario, suite = config.suite, profile = config.profile, label = config.label, wall = os.time()})
    end
    function LuaExportBeforeNextFrame()
        if not output then return end
        local ok, err = pcall(function()
            local t = model_time()
            if not t or t < 0 then return end
            if done then
                if not done_marker then
                    done_marker = true
                    local f = assert(io.open(directory .. "/Logs/p4-done.txt", "wb"))
                    f:write(json({status = failure and "FAILED" or "FINISHED", t = t, rows = row_count, failure = failure}), "\n")
                    f:close()
                end
                return
            end
            tick(t)
        end)
        if not ok then
            pcall(function() write({kind = "ERROR", message = "lua: " .. tostring(err)}) end)
            failure = tostring(err); done = true
        end
    end
    function LuaExportStop()
        if output then
            pcall(function() write({kind = "STOP", rows = row_count, failure = failure}) end)
            output:close(); output = nil
        end
    end
    -- Same chain as P4 / the sweep: the owner's real camera-only HMD bridge or the module's combined exporter.
    if config.load_laser_export then
        local path = directory .. "/Mods/aircraft/AMX/Cockpit/Scripts/Host/laser_export.lua"
        local ok, err = pcall(dofile, path)
        if not ok then pcall(function() io.open(directory .. "/Logs/p4-laser-export-error.txt", "wb"):write(tostring(err)) end) end
    end
    if config.load_camera_bridge then
        local path = directory .. "/Scripts/AMX-HMD-Camera.lua"
        local ok, err = pcall(dofile, path)
        if not ok then pcall(function() io.open(directory .. "/Logs/p4-camera-bridge-error.txt", "wb"):write(tostring(err)) end) end
    end
end

return C
