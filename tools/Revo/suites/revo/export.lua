-- QA9 suite "revo" (R3) - Export half: the harness flies the Player's AMX_M to the basket of an AI drogue tanker (server.lua spawns it), through the radio command menu
-- (R3 hook) and the simulator's own REFUELING events, with the refuelling probe, the FUEL / IFR page and the fuel state of the cockpit recorded all along.
--   PREP      cockpit: MFD1 -> FUEL page (Mfd1Oss20, Mfd1Oss27), flight refuelling selected (FuelFlightRefuelSelect); radio menu opened on the tanker item and closed (no call sent)
--   TRIM      a few seconds of the harness altitude / speed hold, averaged: the pilot starts with that stick and throttle (bump-less take-over)
--   APPROACH  RAW mode: Tools/Native refuel_pilot.lua control law (copy: revo_pilot.lua) - closes on the basket, asks the tanker through the menu, makes contact, fills, breaks away
--   POST      back to altitude hold, final dumps; in the two-aircraft preset waits for the AI wingman to finish
-- Rows (p4-probe.jsonl): R (pilot state 4 Hz, tip in the tanker frame against both baskets), CK (cockpit 1 Hz), CNT (hook counters), MENU_REQ, PARAMS / IND dumps, MARK.
local lfs = require("lfs")
local C = dofile(lfs.writedir():gsub("\\", "/") .. "Scripts/qa9_common.lua")
local directory = C.directory
local pilot_module = dofile(directory .. "/Scripts/revo_pilot.lua")
local cam_module = dofile(directory .. "/Scripts/r4_cam.lua")
local opts = C.opts
local finite = C.finite

local PRESETS = {T1R = {side = "right"}, T1L = {side = "left"}, T1RL = {side = "right", switch = true}, T2 = {side = "right", wing = true}, T2L = {side = "left", wing = true},
    CTRLR = {side = "right", wing = true, passive = true}, CTRLL = {side = "left", wing = true, passive = true}}
local preset = PRESETS[opts.preset or "T1R"] or error("unknown preset " .. tostring(opts.preset))
local TANKERS = {
    KC390 = {baskets = {left = {-31.000, -7.113588, -14.044853}, right = {-31.000, -7.113590, 13.951383}}},
    KC130 = {baskets = {left = {-28.338, -3.153, -13.884}, right = {-28.338, -3.153, 13.913}}},
    KC135MPRS = {baskets = {left = {-34.535, -4.026, -18.837}, right = {-34.535, -4.026, 18.806}}},
    S3B = {baskets = {left = {-16.04, -1.7497, -3.86}, right = {-16.04, -1.7497, -3.86}}},
    IL78M = {baskets = {left = {-29.85, -2.31, -16.14}, right = {-29.85, -2.31, 16.14}}},
}
local tk = TANKERS[opts.tanker or "KC130"] or error("unknown tanker")
local BASKET = tk.baskets[preset.side]
local TIP = opts.tip or {5.487, 0.765, 0.765}
local TANKER_UNIT = "R3 Tanker"
local TANKER_ITEM = opts.tanker_item or 6                  -- F6 = Tanker in the radio command menu (native runs)
local FUEL_CAPACITY = opts.fuel_capacity or 2790
local COCKPIT_PARAMS = {"AAR_", "AMX_AAR_", "AMX_FUEL_FLIGHT", "AMX_FUEL_CONTROL_FLIGHT", "EICAS_FUEL", "AMX_FUEL_INTERNAL", "AMX_FUEL_TANK_SUM", "IFR_"}
local scp01 = {wanted = opts.scp01_bridge == true, loaded = false, err = nil}

local function read_text(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local text = f:read("*a")
    f:close()
    return text
end
local function read_counters()
    local text = read_text(directory .. "/Logs/r3-events.txt")
    if not text then return nil end
    local out = {}
    for key, value in text:gmatch("(%a[%w_]*)=(%d+)") do out[key] = tonumber(value) end
    if out.seq == nil then return nil end                  -- the hook writes seq last: a read without it is a partial one
    return out
end
-- R4: the tanker's "return pre-contact" (it takes the receiver back to the pre-contact dialog) is counted by the hook (return_pre); the Export state cannot read the hook's long-open
-- radio / menu logs, so everything it needs from them comes through r3-events.txt.
local menu_seq = 0
local function request_menu(tokens, gap)
    menu_seq = menu_seq + 1
    local f = io.open(directory .. "/Logs/r3-menu-req.txt", "ab")
    if f then f:write(string.format("%d|%s|%.2f\n", menu_seq, tokens, gap or 0.9)); f:close() end
    C.write({kind = "MENU_REQ", seq = menu_seq, tokens = tokens, t = C.model_time()})
    return menu_seq
end
-- The AMX radio puts its intercom in auto mode when the native menu key (iCommandToggleCommandMenu = 179) reaches the aircraft (Host/AMXradio_device.lua MENU_KEY);
-- without that the menu has no radio to tune to the tanker's 251 MHz and the call is never heard. So the key goes in as a command and the hook then chooses
-- the items (OPEN_IF_CLOSED only if the key did not open the menu).
local MENU_KEY = opts.menu_key or 179
local function menu_key()
    local ok = C.call(LoSetCommand, MENU_KEY)
    C.write({kind = "MENU_KEY", command = MENU_KEY, t = C.model_time()})
    return ok
end
local function menu_by_hook(item2)
    menu_key()
    return request_menu("STATE,AUTO,OPEN_IF_CLOSED,ITEM:" .. TANKER_ITEM .. (item2 and (",ITEM:" .. item2) or "") .. ",STATE", 1.0)
end
-- R4: with opts.menu_keys the call is attempted with the KEYBOARD, the human way: the runner (R4\Run-FuncFlight-R4.ps1) presses \ , F6, F<item> with Windows SendInput, answering in
-- Logs/r4-key-ack.txt. SAFEGUARDS (coordinator, 22/11 19:38; the owner uses the PC at the same time): the runner sends a key only while the window of its own DCS is exactly the
-- foreground one, checked before every key, never brings it to the front and never sends anything to another window; the sequence is the minimal \ , F6, F<item>; the first key that
-- cannot be sent ends the request. "\" goes alone first and the hook reports whether the communication menu really opened (r3-events.txt: menu_seq / menu_visible); only then F6 and
-- F<item> follow. At most KEY_VARIANTS attempts (2) of the "\" key; when the menu does not open after them, the keyboard is given up for the rest of the flight ("keyboard not viable
-- without risk": KEYS_INVIAVEL) and the hook's menu relay (the very functions those keys end in) makes this and every later call; the same if the tanker does not answer a key request.
-- Marks: KEY_REQ (rows), KEYS_VARIANT_FAILED, KEYS_MENU_OPEN, KEYS_SENT, KEYS_FALLBACK / KEYS_NO_REPLY / KEYS_INVIAVEL.
local KEY_VARIANTS = {{"BACKSLASH", 150}, {"OEM102", 200}}
local key_seq, key_job, key_dead, key_variant, key_stats = 0, nil, false, nil, {sent = 0, fallback = 0, no_reply = 0}
local last_key_progress
local function key_progress()
    local c = read_counters()
    return c and ((c.proceed or 0) + (c.cleared or 0) + (c.contact_msg or 0)) or 0
end
local function key_write(keys, hold, gap)
    key_seq = key_seq + 1
    local f = io.open(directory .. "/Logs/r4-key-req.txt", "ab")
    if f then f:write(string.format("%d|%s|%d|%d\n", key_seq, keys, hold, gap)); f:close() end
    C.write({kind = "KEY_REQ", seq = key_seq, keys = keys, t = C.model_time()})
    return key_seq
end
local function key_ack(seq)
    local text = read_text(directory .. "/Logs/r4-key-ack.txt")
    local status
    if text then
        for line in text:gmatch("[^\r\n]+") do
            local s, kind, a = line:match("^(%d+)|(%a+)|([^|]*)")
            if tonumber(s) == seq and kind == "DONE" then status = a end
        end
    end
    return status
end
-- visible flag the hook reported for the STATE token of menu request number seq (r3-events.txt: menu_seq / menu_visible); nil until it is there
local function menu_visible_after(seq)
    local c = read_counters()
    if c and c.menu_seq == seq then return c.menu_visible == 1 end
    return nil
end
local function key_fail(job, why)
    key_stats.fallback = key_stats.fallback + 1
    key_dead = true
    C.mark("KEYS_FALLBACK", {seq = job.seq, status = why, stage = job.stage})
    key_job = nil
    menu_by_hook(job.item2)
end
local function key_start_variant(job, index)
    local variant = KEY_VARIANTS[index]
    job.variant, job.stage, job.t = index, "BS", C.model_time()
    job.seq = key_write(variant[1], variant[2], 0)
end
local function ask_tanker(item2)
    if not opts.menu_keys or not item2 or key_dead then return menu_by_hook(item2) end
    if last_key_progress ~= nil and key_progress() == last_key_progress then
        -- the previous key request went all the way through and the tanker said nothing: the keys do not reach the radio, the relay takes over
        key_stats.no_reply = key_stats.no_reply + 1
        key_dead = true
        C.mark("KEYS_NO_REPLY", {sent = key_stats.sent})
        return menu_by_hook(item2)
    end
    if key_job then return "K" .. key_job.seq end
    key_job = {item2 = item2}
    key_start_variant(key_job, key_variant or 1)
    return "K" .. key_job.seq
end
local function key_tick(t)
    local job = key_job
    if not job then return end
    if job.stage == "BS" then
        local status = key_ack(job.seq)
        if status == "OK" then
            job.state_seq = request_menu("STATE", 1.0)             -- the hook says whether the menu is open now
            job.stage, job.t = "STATE", t
        elseif status or t - job.t > 12 then
            key_fail(job, status or "TIMEOUT")
        end
    elseif job.stage == "STATE" then
        local visible = menu_visible_after(job.state_seq)
        if visible == true then
            key_variant = job.variant
            C.mark("KEYS_MENU_OPEN", {seq = job.seq, variant = KEY_VARIANTS[job.variant][1]})
            last_key_progress = key_progress()
            job.rest_seq = key_write("F" .. TANKER_ITEM .. ",F" .. job.item2, 150, 1000)
            job.stage, job.t = "REST", t
        elseif visible == false then
            if not key_variant and job.variant < #KEY_VARIANTS then
                C.mark("KEYS_VARIANT_FAILED", {variant = KEY_VARIANTS[job.variant][1]})
                key_start_variant(job, job.variant + 1)
            else
                C.mark("KEYS_INVIAVEL", {attempts = job.variant, note = "keyboard not viable without risk: the menu did not open"})
                key_fail(job, "MENU_NOT_OPEN")
            end
        elseif t - job.t > 8 then
            key_fail(job, "NO_STATE")
        end
    elseif job.stage == "REST" then
        local status = key_ack(job.rest_seq)
        if status == "OK" then
            key_stats.sent = key_stats.sent + 1
            C.mark("KEYS_SENT", {seq = job.rest_seq, first = job.seq})
            key_job = nil
        elseif status or t - job.t > 12 then
            key_fail(job, status or "TIMEOUT_REST")
        end
    end
end
-- A screenshot request that does not stop the control loop (C.shot waits 1.2 s of model time).
local shot_no = 100
local function shot_nowait(name)
    shot_no = shot_no + 1
    local f = io.open(directory .. "/Logs/qa9-shot-req.txt", "ab")
    if f then f:write(string.format("%d|%s\n", shot_no, (tostring(name):gsub("[^%w_-]", "_")))); f:close() end
    C.write({kind = "SHOT", n = shot_no, name = name, t = C.model_time()})
end

local function world_pose(name)
    local objects = C.call(LoGetWorldObjects, "units")
    if type(objects) ~= "table" then objects = C.call(LoGetWorldObjects) end
    if type(objects) ~= "table" then return nil end
    for _, object in pairs(objects) do
        if type(object) == "table" and object.UnitName == name then
            local p = object.Position
            if type(p) == "table" and type(p.p) == "table" then p = p.p end
            if type(p) == "table" and finite(p.x) and finite(p.y) and finite(p.z) and finite(tonumber(object.Heading)) then
                return {x = p.x, y = p.y, z = p.z, heading = tonumber(object.Heading), pitch = tonumber(object.Pitch) or 0, bank = tonumber(object.Bank) or 0}
            end
        end
    end
end
local function own_pose()
    local sd = C.call(LoGetSelfData)
    if type(sd) ~= "table" or type(sd.Position) ~= "table" then return nil end
    local p = sd.Position
    local adi_pitch, adi_bank = C.call(LoGetADIPitchBankYaw)
    if not (finite(p.x) and finite(p.y) and finite(p.z) and finite(sd.Heading) and finite(sd.Pitch) and finite(sd.Bank)) then return nil end
    return {x = p.x, y = p.y, z = p.z, heading = sd.Heading, pitch = sd.Pitch, bank = sd.Bank, speed = C.call(LoGetTrueAirSpeed),
        adi_bank = finite(adi_bank) and adi_bank or nil, adi_pitch = adi_pitch}
end
local function fuel_internal_kg()
    local engine = C.call(LoGetEngineInfo)
    return type(engine) == "table" and pilot_module.fuel_kg(engine.fuel_internal, FUEL_CAPACITY, opts.fuel_units) or nil
end
local PROBE_ARG = opts.probe_arg or 22
local function probe_args()
    local arg22 = C.call(LoGetAircraftDrawArgumentValue, PROBE_ARG)
    local mech = C.call(LoGetMechInfo)
    local boom = type(mech) == "table" and type(mech.refuelingboom) == "table" and mech.refuelingboom or {}
    return arg22, boom.value, boom.status
end
local function num(name) local v = C.param(name); return type(v) == "number" and v or nil end

-- Cockpit sample at 1 Hz: probe (draw argument 22, mechanism), fuel (engine API vs cockpit), the AAR_* monitor, the page's own text.
local last_ifr, ck_state = nil, {contact = nil}
local function cockpit_row(tag)
    local arg22, boom_value, boom_status = probe_args()
    local camera, own = C.call(LoGetCameraPosition), C.call(LoGetSelfData)
    local cameraDistance
    if camera and camera.p and own and own.Position then
        cameraDistance = math.sqrt((camera.p.x-own.Position.x)^2+(camera.p.y-own.Position.y)^2+(camera.p.z-own.Position.z)^2)
    end
    local engine = C.call(LoGetEngineInfo)
    local row = {kind = "CK", tag = tag, t = C.model_time(), fuel_api_value = engine and engine.fuel_internal, fuel_fraction = fuel_internal_kg() and fuel_internal_kg()/FUEL_CAPACITY, camera_distance = cameraDistance, arg22 = arg22, boom = boom_value, boom_status = boom_status, fuel_internal = fuel_internal_kg(),
        eicas = num("EICAS_FUEL_KG"), internal = num("AMX_FUEL_INTERNAL_KG"), aar_contact = num("AAR_IN_CONTACT"), aar_recv = num("AAR_FUEL_RECV_KGS"),
        aar_flow = num("AMX_AAR_FLOW_KG_S"), aar_safe = num("AAR_WEAPONS_SAFE"), aar_disc = num("AAR_DISCONNECT_LAST"), probe_ext = num("AAR_PROBE_EXTENDED"),
        probe_pos = num("AMX_AAR_PROBE_POSITION"), probe_req = num("AMX_AAR_PROBE_REQUESTS"), selected = num("AMX_FUEL_CONTROL_FLIGHT_SELECTED"),
        flt_on = num("AMX_FUEL_FLIGHT_ON"), flt_fail = num("AMX_FUEL_FLIGHT_FAIL"), flt_complete = num("AMX_FUEL_FLIGHT_COMPLETE"),
        source = C.param("AMX_AAR_CONTACT_SOURCE"), avail = num("AMX_AAR_MONITOR_AVAILABLE"),
        tk_nm = num("AAR_TANKER_DIST_NM"), tk_est = num("AMX_AAR_TANKER_DIST_ESTIMATE"), tk_src = num("AMX_AAR_TANKER_DIST_SOURCE_ID"),
        tk_status = num("AMX_AAR_TANKER_DIST_STATUS_ID")}
    local text = C.param("IFR_STATUS_TEXT")
    if type(text) == "string" then
        row.page_phase = text:match("\nPHASE[ \t]+([^\n]*)")
        row.page_contact = text:match("\nCONTACT[ \t]+([^\n]*)")
        row.page_rec = text:match("\nFUEL REC[ \t]+([^\n]*)")
        row.page_tanker = text:match("\nTANKER[ \t]+([^\n]*)")
        row.page_src = text:match("\nSRC[ \t]+([^\n]*)")
        if text ~= last_ifr then
            last_ifr = text
            C.write({kind = "IFRTXT", t = row.t, tag = tag, text = text})
        end
    end
    C.write(row)
    return row
end

-- Menu probe in PREP: the same functions the keys end in, no tanker call is sent (F6 only enters the tanker submenu).
local probe_capture
local function prep()
    C.mark("PREP_BEGIN", {preset = opts.preset or "T1R", side = preset.side, basket = BASKET, tip = TIP, scp01_bridge_wanted = scp01.wanted, scp01_bridge_loaded = scp01.loaded, scp01_bridge_error = scp01.err})
    C.call(LoSetCommand, 7)
    C.truth_row("PREP_START")
    if not opts.generic then
        C.click("Mfd1Oss20", 1)
        C.click("Mfd1Oss27", 1)
        C.wait(1.0)
        local text = C.param("IFR_STATUS_TEXT")
        C.check("R3_FUEL_PAGE_OPEN", type(text) == "string" and text:find("IFR / REVO", 1, true) ~= nil, {text = text})
        C.click("FuelFlightRefuelSelect", 1)
        C.wait(0.6)
        C.check("R3_FLIGHT_REFUEL_SELECTED", num("AMX_FUEL_CONTROL_FLIGHT_SELECTED") == 1, {selected = num("AMX_FUEL_CONTROL_FLIGHT_SELECTED")})
        cockpit_row("PREP")
        C.dump_params_subset("PREP", COCKPIT_PARAMS)
        C.shot("fuel_page_selected")
    else
        -- Receivers other than the AMX: the refuelling probe is extended by the aircraft's own command (toggle) and checked on its draw argument.
        local before = C.call(LoGetAircraftDrawArgumentValue, PROBE_ARG)
        if opts.probe_device and opts.probe_action then
            local device = C.call(GetDevice, opts.probe_device)
            local ok, error = pcall(function() device:performClickableAction(opts.probe_action, opts.probe_value or 1) end)
            C.wait(opts.probe_wait_s or 6)
            C.mark("PROBE_SWITCH", {device=opts.probe_device, action=opts.probe_action, ok=ok, error=not ok and tostring(error) or nil,
                arg=PROBE_ARG,before=before,after=C.call(LoGetAircraftDrawArgumentValue,PROBE_ARG)})
        elseif opts.probe_cmd then
            local ok = C.call(LoSetCommand, opts.probe_cmd, opts.probe_value or 1)
            C.wait(opts.probe_wait_s or 6)
            C.mark("PROBE_CMD", {command = opts.probe_cmd, ok = ok and true or false, arg = PROBE_ARG, before = before, after = C.call(LoGetAircraftDrawArgumentValue, PROBE_ARG)})
        else
            C.mark("PROBE_CMD", {command = "none", arg = PROBE_ARG, before = before})
        end
        cockpit_row("PREP")
        C.shot("probe_extended")
    end
    C.call(LoSetCommand, 35)
    C.call(LoSetCommand, 16)
    probe_capture = {start = C.model_time()}
    C.wait(4)
    C.call(LoSetCommand, 7)
    probe_capture = nil
    if not preset.passive then
        ask_tanker(nil)
        C.wait(5.5)
        C.shot("radio_menu_tanker_item")
        request_menu("CLOSE,STATE", 0.6)
        C.wait(1.5)
    end
    C.dump_params_subset("RADIO_PREP", {"AMX_COM1", "AMX_COM2", "UFCP_COM1", "UFCP_COM2", "AMX_NATIVE_RADIO"})
end

-- Average stick and throttle the harness holds in level flight: the pilot takes over with them.
local trim = {pitch = 0, roll = 0, thr = 0.12, n = 0}
local function trim_window()
    local t0 = C.model_time()
    local seen = 0
    while C.model_time() - t0 < (opts.trim_s or 5) do
        local c = C.flight.cmd
        if c and finite(c.pitch) and finite(c.thr) then
            seen = seen + 1
            local k = 1 / seen
            trim.pitch = trim.pitch + k * (c.pitch - trim.pitch)
            trim.thr = trim.thr + k * (c.thr - trim.thr)
            if seen == 1 then trim.pitch, trim.thr = c.pitch, c.thr end
        end
        coroutine.yield()
    end
    trim.n = seen
    C.mark("TRIM", {pitch = trim.pitch, thr = trim.thr, n = seen, sign_pitch = C.sign.pitch, sign_roll = C.sign.roll})
end

local pilot_done
-- R4: close-up pictures of the probe in the basket. The command ids of the view commands come from the GUI hook's IDS| row (Input table of the simulator); the controller
-- (r4_cam.lua) moves the F2 external camera by measure-and-correct and asks for one picture per view (cam_<name>). Distances: camera to the aircraft's reference point (r) and to the probe tip (d_tip).
local CAM_TARGETS = {
    {name = "front_low", az = 15, el = -20, r = 11},     -- ahead of the nose, below: the ring and the probe tip from the front
    {name = "side_right", az = 65, el = 8, r = 10},      -- right front quarter: the probe is on the right of the nose, seen almost from the side
    {name = "top", az = 20, el = 60, r = 10},            -- above and ahead of the nose, looking down on the probe
    {name = "front_high_right", az = 40, el = 30, r = 10},
}
local function view_ids()
    -- the hook puts the command ids it found into r3-events.txt (the Export state cannot read the hook's long-open r3-menu.log)
    local c = read_counters()
    if not c then return nil end
    local ids = {}
    for name, value in pairs(c) do
        if name:match("^[iI]Command") then ids[name] = value end
    end
    if next(ids) == nil then return nil end
    return ids
end
local function make_cam()
    local raw = view_ids()
    if not raw then C.mark("CAM_NO_IDS_ROW"); return nil end
    local ids = {air = raw.iCommandViewAir or opts.ext_view_cmd or 8, cockpit = raw.iCommandViewCockpit or 7, left = raw.iCommandViewLeft, right = raw.iCommandViewRight,
        up = raw.iCommandViewUp, down = raw.iCommandViewDown, stop = raw.iCommandViewStop, fwd = raw.iCommandViewForward, back = raw.iCommandViewBack,
        fwd_stop = raw.iCommandViewForwardStop, back_stop = raw.iCommandViewBackStop, hor_abs = raw.iCommandViewHorizontalAbs, ver_abs = raw.iCommandViewVerticalAbs,
        zin = raw.iCommandViewExternalZoomIn, zin_stop = raw.iCommandViewExternalZoomInStop, free = raw.iCommandViewFree, free_jump = raw.iCommandViewFreeJump}
    C.mark("CAM_IDS", ids)
    return cam_module.new({ids = ids, targets = opts.cam_targets or CAM_TARGETS, tip = TIP, basis = pilot_module.basis, keys_only = opts.cam_keys_only, no_pose = opts.cam_no_pose,
        lead_ticks = opts.cam_lead_ticks,
        cmd = function(id, value) if value == nil then return C.call(LoSetCommand, id) end return C.call(LoSetCommand, id, value) end,
        camera = function() return C.call(LoGetCameraPosition) end,
        set_camera = function(pose) return C.call(LoSetCameraPosition, pose) end,
        shot = function(name) shot_nowait(name) end, log = function(r) C.write(r) end})
end
local function fly()
    local setup = {basket = BASKET, tip = TIP, fuel_capacity = FUEL_CAPACITY, pitch_trim = trim.pitch, pitch_clamp = math.abs(trim.pitch) + 0.12,
        thr_trim = trim.thr, thr_hi = math.max(0.4, trim.thr + 0.15), thr_max = math.max(0.6, trim.thr + 0.25), thr_lo = math.min(-0.85, trim.thr - 0.3)}
    -- R4: T1RL aims at the right basket first and, when the tip has gone through its point without a REFUELING event, at the left one.
    if preset.switch then
        setup.switch_basket = tk.baskets.left
        setup.pass_miss_s = opts.pass_miss_s or 10
    end
    for key, value in pairs(opts.params or {}) do setup[key] = value end
    local pilot = pilot_module.new(setup)
    local t_start = C.model_time()
    C.mark("PILOT_START", {basket = BASKET, tip = TIP, pitch_trim = setup.pitch_trim, thr_trim = setup.thr_trim, switch = preset.switch and true or false,
        ready_cmd = opts.ready_cmd})
    C.mode = "RAW"
    C.raw.pitch, C.raw.roll, C.raw.thr, C.raw.rudder = C.sign.pitch * trim.pitch, 0, trim.thr, 0
    local next_row, next_ck, next_cnt = 0, 0, 0
    local counters, last_counters = nil, {}
    local last_stage, last_contact, tanker_missing_since = nil, nil, nil
    local contact_marks = {}
    local contact_shots_seen=0
    local ext = {state = 0}
    local max_s = opts.pilot_max_s or 340
    local fill_t0
    local return_pre_n, last_return_pre, last_misses, last_switched, ready_cmd_used = 0, 0, 0, 0, false
    local cam_ctl, cam_failed = nil, false
    while true do
        local t = C.model_time()
        if t - t_start > max_s then pilot_done = {ok = false, reason = "EXPORT_PILOT_TIMEOUT"}; break end
        if t >= next_cnt then
            next_cnt = t + 0.5
            counters = read_counters() or counters
            return_pre_n = counters and counters.return_pre or 0
            key_tick(t)
            if return_pre_n ~= last_return_pre then
                last_return_pre = return_pre_n
                C.mark("RETURN_PRE_CONTACT", {count = return_pre_n})
            end
            if counters then
                local changed = false
                for key, value in pairs(counters) do if last_counters[key] ~= value then changed = true; last_counters[key] = value end end
                if changed then
                    local row = {kind = "CNT", t = t}
                    for key, value in pairs(counters) do row[key] = value end
                    C.write(row)
                end
            end
        end
        local own, tanker = own_pose(), world_pose(TANKER_UNIT)
        if own and tanker and finite(own.speed) then
            tanker_missing_since = nil
            local events = {contact_count = counters and counters.contact or 0, stop_count = counters and counters.stop or 0,
                proceed_count = counters and counters.proceed or 0, cleared_count = counters and counters.cleared or 0, return_pre_count = return_pre_n}
            if events.contact_count>contact_shots_seen then
                contact_shots_seen=events.contact_count
                shot_nowait("native_contact_cockpit_" .. contact_shots_seen)
                if opts.contact_shots then probe_capture={start=t+2,contact=true,seq=contact_shots_seen} end
                C.mark("NATIVE_CONTACT_SNAPSHOT",{seq=contact_shots_seen,time=t})
            end
            local out = pilot.step({time = t, own = own, tanker = tanker, events = events, fuel = fuel_internal_kg()})
            C.raw.pitch, C.raw.roll, C.raw.thr, C.raw.rudder = C.sign.pitch * out.pitch, C.sign.roll * out.roll, out.throttle, out.rudder or 0
            if out.stage ~= last_stage then
                C.mark("PILOT_STAGE", {stage = out.stage, prev = last_stage})
                if out.stage == "PRECONTACT" or out.stage == "CONTACT" or out.stage == "FILL" or out.stage == "BREAK" then
                    cockpit_row("STAGE_" .. out.stage)
                    shot_nowait("stage_" .. out.stage)
                end
                if out.stage == "FILL" then fill_t0 = t end
                last_stage = out.stage
            end
            local status = out.status or {}
            if (status.misses or 0) ~= last_misses then
                last_misses = status.misses or 0
                C.mark("PILOT_MISS", {misses = last_misses, along = status.along, up = status.up, right = status.right})
                shot_nowait("miss_" .. last_misses)
            end
            if (status.switched or 0) ~= last_switched then
                last_switched = status.switched or 0
                C.mark("PILOT_SWITCH", {to = "left", basket = tk.baskets.left})
            end
            if out.key then
                if out.key == "READY" and opts.ready_cmd and not ready_cmd_used then
                    -- The first "ready pre-contact" goes in as the aircraft command (iCommandPlaneRefuelingReadyPreContact) instead of the menu; a repeat falls back to the menu.
                    ready_cmd_used = true
                    local ok = C.call(LoSetCommand, opts.ready_cmd)
                    C.mark("PILOT_KEY", {key = out.key, via = "LoSetCommand", command = opts.ready_cmd, ok = ok and true or false})
                else
                    local seq = ask_tanker(1)
                    C.mark("PILOT_KEY", {key = out.key, seq = seq})
                end
            end
            -- opt-in: the close-up camera (r4_cam.lua), started opts.cam_start_s after the transfer began and never allowed to break the pilot
            if opts.cam_closeups and fill_t0 and not cam_ctl and not cam_failed and (t - fill_t0) >= (opts.cam_start_s or 4) then
                local ok_cam, ctl = pcall(make_cam)
                if ok_cam and ctl then cam_ctl = ctl else cam_failed = true; C.mark("CAM_INIT_FAIL", {error = tostring(ctl)}) end
            end
            if cam_ctl and not cam_ctl.finished then
                local ok_tick, err_tick = pcall(cam_ctl.tick, t, own)
                if not ok_tick then C.mark("CAM_TICK_ERROR", {error = tostring(err_tick)}); cam_ctl.finished = true end
            end
            -- opt-in: two external-view pictures of the probe in the basket during the transfer (command 8 = external view, 7 = cockpit; 21 = external view of the own plane)
            if opts.ext_shots and not opts.cam_closeups and fill_t0 then
                local since = t - fill_t0
                if ext.state == 0 and since >= (opts.ext_at_s or 8) then
                    ext.state, ext.t = 1, t
                    C.call(LoSetCommand, opts.ext_view_cmd or 8)
                    C.mark("EXT_VIEW_ON", {command = opts.ext_view_cmd or 8})
                elseif ext.state == 1 and t - ext.t >= 2.0 then ext.state, ext.t = 2, t; shot_nowait("ext_view_fill_a")
                elseif ext.state == 2 and t - ext.t >= 3.0 then ext.state, ext.t = 3, t; shot_nowait("ext_view_fill_b")
                elseif ext.state == 3 and t - ext.t >= 1.5 then
                    ext.state = 4
                    C.call(LoSetCommand, 7)
                    C.mark("COCKPIT_VIEW_BACK")
                end
            end
            if t >= next_row then
                next_row = t + 0.25
                local status = out.status or {}
                local ll, lu, lr = pilot_module.relative(own, tanker, TIP, tk.baskets.left)
                local rl, ru, rr = pilot_module.relative(own, tanker, TIP, tk.baskets.right)
                local arg22 = C.call(LoGetAircraftDrawArgumentValue, PROBE_ARG)
                C.write({kind = "R", t = t, stage = out.stage, along = status.along, up = status.up, right = status.right, along_rate = status.along_rate,
                    up_rate = status.up_rate, right_rate = status.right_rate, target_along = status.target_along, close = status.close,
                    cmd_pitch = out.pitch, cmd_roll = out.roll, cmd_thr = out.throttle, thr_i = status.thr_i, pitch_i = status.pitch_i,
                    bank_wanted = status.bank_wanted, bank = status.bank, tas = own.speed, ias = C.call(LoGetIndicatedAirSpeed), alt = own.y,
                    own_pitch = own.pitch, fuel = fuel_internal_kg(), arg22 = arg22, switched = status.switched, misses = status.misses,
                    left_f = ll, left_u = lu, left_r = lr, right_f = rl, right_u = ru, right_r = rr,
                    d_left = math.sqrt(ll * ll + lu * lu + lr * lr), d_right = math.sqrt(rl * rl + ru * ru + rr * rr),
                    tanker_pitch = tanker.pitch, tanker_bank = tanker.bank, tanker_heading = tanker.heading, own_heading = own.heading})
            end
            if t >= next_ck then
                next_ck = t + 1.0
                local row = cockpit_row("PILOT")
                local contact = row.aar_contact
                if contact ~= last_contact then
                    if last_contact ~= nil then
                        C.mark(contact == 1 and "AAR_CONTACT_ON" or "AAR_CONTACT_OFF", {aar_recv = row.aar_recv, fuel_internal = row.fuel_internal})
                        C.dump_params_subset(contact == 1 and "AAR_CONTACT_ON" or "AAR_CONTACT_OFF", COCKPIT_PARAMS)
                        shot_nowait(contact == 1 and "aar_contact_on" or "aar_contact_off")
                    end
                    last_contact = contact
                end
                if fill_t0 and not contact_marks.fill30 and t - fill_t0 >= 30 then
                    contact_marks.fill30 = true
                    C.dump_params_subset("FILL_30S", COCKPIT_PARAMS)
                    C.dump_indications("FILL_30S", 0, 3)
                end
            end
            if out.done then pilot_done = out.done; break end
        else
            tanker_missing_since = tanker_missing_since or t
            if t - tanker_missing_since > 20 then pilot_done = {ok = false, reason = own and "NO_TANKER" or "NO_OWNSHIP"}; break end
        end
        coroutine.yield()
    end
    -- the close-up camera must never outlive the pilot: back to the cockpit view whatever state it was left in
    if cam_ctl and not cam_ctl.finished then pcall(cam_ctl.abort) end
    C.mode = "ALT"
    C.target.alt = nil
    C.mark("PILOT_DONE", {ok = pilot_done and pilot_done.ok, reason = pilot_done and pilot_done.reason, refills = pilot_done and pilot_done.refills,
        cam = cam_ctl and {mode = cam_ctl.mode, views = #cam_ctl.results, error = cam_ctl.error} or nil})
end

-- R4 control flights (CTRLR / CTRLL): the Player makes no call and flies no approach (the harness' altitude / speed hold goes on); the AI receiver (server.lua) goes to the tanker by
-- itself and the server script logs the tanker's hoses and the simulator's REFUELING events.
local function passive()
    local t0 = C.model_time()
    local max_s = opts.passive_s or 300
    local next_ck, next_cnt = 0, 0
    local counters
    pilot_done = {ok = true, reason = "PASSIVE"}
    C.mark("PASSIVE_START", {preset = opts.preset, max_s = max_s})
    while true do
        local t = C.model_time()
        if t - t0 > max_s then pilot_done = {ok = false, reason = "PASSIVE_TIMEOUT"}; break end
        if t >= next_cnt then
            next_cnt = t + 1
            counters = read_counters() or counters
            if counters and (counters.wing_contact or 0) >= 1 and (counters.wing_stop or 0) >= (counters.wing_contact or 0) then pilot_done = {ok = true, reason = "WING_DONE"}; break end
        end
        if t >= next_ck then next_ck = t + 2.0; cockpit_row("PASSIVE") end
        coroutine.yield()
    end
    C.mark("PILOT_DONE", {ok = pilot_done.ok, reason = pilot_done.reason})
end

local function post()
    cockpit_row("POST")
    C.dump_params_subset("POST", COCKPIT_PARAMS)
    C.dump_indications("POST", 0, 3)
    C.truth_row("POST")
    C.shot("post_fuel_page")
    local t0 = C.model_time()
    local limit = opts.observe_ramp and math.max(0,(opts.observe_until_s or 350)-t0) or preset.wing and (opts.post_wing_s or 120) or (opts.post_s or 20)
    while C.model_time() - t0 < limit do
        local counters = read_counters()
        if preset.wing and counters and (counters.wing_contact or 0) >= 1 and (counters.wing_stop or 0) >= (counters.wing_contact or 0) then break end
        cockpit_row("POST_WAIT")
        C.wait(2.0)
    end
    cockpit_row("END")
    C.write({kind = "SUMMARY", t = C.model_time(), pilot = pilot_done, preset = opts.preset or "T1R", side = preset.side, counters = read_counters(), keys = key_stats})
end

C.run(function()
    -- Before the harness' calibration is over: the probe (draw argument 22, AMX_AAR_PROBE_REQUESTS) from the first frame on - the module's keeper has to extend it.
    local next_early = C.model_time() or 0
    while not C.flight.ready do
        local t = C.model_time() or 0
        if t >= next_early then
            next_early = t + 0.5
            cockpit_row("EARLY")
        end
        coroutine.yield()
    end
    C.wait_flight_ready()
    C.mode = "ALT"; C.target.tas = opts.hold_tas or 150; C.target.alt = nil; C.target.bank = 0
    C.step("PREP", prep)
    if preset.passive then
        C.step("PASSIVE", passive)
    else
        C.step("TRIM", trim_window)
        C.step("APPROACH", fly)
    end
    C.step("POST", post)
end)

-- Opt-in (opts.scp01_bridge): the owner's SCP-01 radar Export bridge, chained over the harness callbacks exactly as the module's laser exporter is
-- (it publishes RDR_EXP_* incl. the flagged tanker, the only source the FUEL page's TANKER distance / PRE-CONTACT phase can use in this profile).
if scp01.wanted then
    local ok, err = pcall(dofile, directory .. "/Scripts/AMX_SCP01_Radar_Export_bridge.lua")
    scp01.loaded, scp01.err = ok, (not ok) and tostring(err) or nil
end

if opts.observe_ramp then
    local next_capture, phase, phase_start, pose = 30, nil, nil, nil
    local old_after = LuaExportAfterNextFrame
    function LuaExportAfterNextFrame()
        if old_after then pcall(old_after) end
        local ok, error = pcall(function()
            local t = C.model_time()
            local tanker = world_pose(TANKER_UNIT)
            if not (t and tanker) then return end
            if not phase and t >= next_capture then
                local raw = view_ids() or {}
                C.call(LoSetCommand, raw.iCommandViewFreeJump or 35)
                C.call(LoSetCommand, raw.iCommandViewFree or 16)
                phase, phase_start = "MOVE", t
            end
            if not phase then return end
            local h = tanker.heading
            local eye={x=tanker.x-46*math.cos(h),y=tanker.y-9,z=tanker.z-46*math.sin(h)}
            local look={x=tanker.x-12*math.cos(h),y=tanker.y-1,z=tanker.z-12*math.sin(h)}
            local function normal(v)
                local n=math.sqrt(v.x*v.x+v.y*v.y+v.z*v.z)
                return {x=v.x/n,y=v.y/n,z=v.z/n}
            end
            local f=normal({x=look.x-eye.x,y=look.y-eye.y,z=look.z-eye.z})
            local z=normal({x=-f.z,y=0,z=f.x})
            local y={x=z.y*f.z-z.z*f.y,y=z.z*f.x-z.x*f.z,z=z.x*f.y-z.y*f.x}
            pose={p=eye,x=f,y=y,z=z}
            C.call(LoSetCameraPosition,pose)
            if phase=="MOVE" and t-phase_start>=1 then
                local camera=C.call(LoGetCameraPosition)
                local error=camera and math.sqrt((camera.p.x-eye.x)^2+(camera.p.y-eye.y)^2+(camera.p.z-eye.z)^2)
                C.mark("RAMP_REAR_CAMERA",{time=t,error=error})
                shot_nowait("ramp_rear_"..next_capture)
                phase="SHOT"
            elseif phase=="SHOT" and t-phase_start>=4 then
                C.call(LoSetCommand,7)
                phase=nil
                next_capture=next_capture+30
            end
        end)
        if not ok then C.mark("RAMP_CAMERA_ERROR",{error=tostring(error)}) end
    end
end

local probe_after = LuaExportAfterNextFrame
function LuaExportAfterNextFrame()
    if probe_after then pcall(probe_after) end
    if not probe_capture then return end
    local now=C.model_time()
    if now<probe_capture.start then return end
    if probe_capture.contact and not probe_capture.entered then
        C.call(LoSetCommand,35);C.call(LoSetCommand,16);probe_capture.entered=true
    end
    if probe_capture.contact and now-probe_capture.start>=4 then
        C.call(LoSetCommand,7);probe_capture=nil;return
    end
    local ok, error = pcall(function()
        local own = own_pose()
        if not own then return end
        local forward, up, right = pilot_module.basis(own.heading, own.pitch, own.bank)
        local eye, target = {}, {}
        for i, axis in ipairs({"x", "y", "z"}) do
            target[axis] = own[axis] + TIP[1]*forward[i] + TIP[2]*up[i] + TIP[3]*right[i]
            eye[axis] = target[axis] + 3*forward[i] + 2*up[i] + (TIP[3]<0 and -7 or 7)*right[i]
        end
        if TIP[1] > 9 then
            for i, axis in ipairs({"x", "y", "z"}) do
                target[axis]=own[axis]+2*forward[i]+up[i]
                eye[axis]=own[axis]+2*forward[i]+5*up[i]+(TIP[3]<0 and -25 or 25)*right[i]
            end
        end
        local length = math.sqrt((target.x-eye.x)^2+(target.y-eye.y)^2+(target.z-eye.z)^2)
        local f = {x=(target.x-eye.x)/length,y=(target.y-eye.y)/length,z=(target.z-eye.z)/length}
        local zn = math.sqrt(f.x*f.x + f.z*f.z)
        local z = {x=-f.z/zn,y=0,z=f.x/zn}
        local y = {x=z.y*f.z-z.z*f.y,y=z.z*f.x-z.x*f.z,z=z.x*f.y-z.y*f.x}
        C.call(LoSetCameraPosition, {p=eye,x=f,y=y,z=z})
        if not probe_capture.sent and C.model_time()-probe_capture.start >= 1 then
            local camera=C.call(LoGetCameraPosition)
            local err=camera and math.sqrt((camera.p.x-eye.x)^2+(camera.p.y-eye.y)^2+(camera.p.z-eye.z)^2)
            C.mark("PROBE_VISIBILITY_CAMERA",{receiver=opts.receiver,error=err,arg=PROBE_ARG,value=C.call(LoGetAircraftDrawArgumentValue,PROBE_ARG)})
            shot_nowait(probe_capture.contact and "contact_closeup_"..probe_capture.seq or "probe_visible_" .. (opts.receiver or "receiver"))
            probe_capture.sent=true
        end
    end)
    if not ok then C.mark("PROBE_CAMERA_ERROR", {error=tostring(error)}) end
end
