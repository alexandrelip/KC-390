-- R4 closed-loop external camera for close-up captures of the probe in the basket (isolated QA9 profile only; nothing of the module).
-- The F2 "own aircraft" external view orbits the aircraft; the Export API tells where the camera really is (LoGetCameraPosition), so every target view (azimuth / elevation / distance
-- around the aircraft's reference point, body frame: azimuth 0 = ahead of the nose, +90 = right, 180 = behind) is reached by measure-and-correct, with the command ids the GUI hook
-- read from the simulator's own Input table (IDS| row of Logs/r3-menu.log). Three ways to move the camera are tried, whichever the simulator answers to:
--   POSE  the Export API's LoSetCameraPosition(pose) refreshed every frame, first in the F2 view and then in the free camera (the pose is built around the probe tip, so azimuth /
--         elevation / distance of this mode are relative to the tip, not to the reference point; it is used only when LoGetCameraPosition() answers with the pose handed over);
--   ABS   the absolute axis commands (iCommandViewHorizontalAbs / VerticalAbs), values -1..1, mapped linearly by a two-point calibration;
--   KEYS  short "key down ... stop" pulses of iCommandViewLeft/Right/Up/Down (and Forward/Back for the distance), the length of each pulse from the response measured on the previous one
--         (acceleration and inertia of the external camera make the response non linear, so no model is assumed; the sign of each command is learnt from the first pulse).
-- Every step and the final pose of every view are logged (CAM rows), so the report states the geometry that was REALLY reached.
local M = {}
local sqrt, atan2, asin, acos, abs, pi = math.sqrt, math.atan2, math.asin, math.acos, math.abs, math.pi

local function finite(v) return type(v) == "number" and v == v and abs(v) < math.huge end
local function deg(r) return r * 180 / pi end
local function wrap(a) return (a + 180) % 360 - 180 end
local function clamp(v, lo, hi) if v < lo then return lo elseif v > hi then return hi end return v end
local function dot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end

-- Camera position in the aircraft body frame (forward, up, right of the reference point) as azimuth / elevation / distance, plus the camera's own look direction check.
function M.rel_pose(cam, own, basis)
    if type(cam) ~= "table" or type(cam.p) ~= "table" or type(own) ~= "table" then return nil end
    if not (finite(cam.p.x) and finite(cam.p.y) and finite(cam.p.z) and finite(own.x) and finite(own.y) and finite(own.z) and finite(own.heading)) then return nil end
    local f, u, r = basis(own.heading, own.pitch or 0, own.bank or 0)
    local d = {cam.p.x - own.x, cam.p.y - own.y, cam.p.z - own.z}
    local cf, cu, cr = dot(d, f), dot(d, u), dot(d, r)
    local radius = sqrt(cf * cf + cu * cu + cr * cr)
    if radius < 0.05 then return nil end
    local pose = {az = deg(atan2(cr, cf)), el = deg(asin(clamp(cu / radius, -1, 1))), r = radius, cf = cf, cu = cu, cr = cr}
    local x = type(cam.x) == "table" and cam.x or nil
    if x and finite(x.x) and finite(x.y) and finite(x.z) then
        local c = -(d[1] * x.x + d[2] * x.y + d[3] * x.z) / radius
        pose.look_deg = deg(acos(clamp(c, -1, 1)))               -- 0 = the camera looks straight at the reference point
    end
    return pose
end

-- cfg: ids{air, free, free_jump, left,right,up,down,stop, fwd,back,fwd_stop,back_stop, hor_abs,ver_abs, zin,zout,zin_stop,zout_stop, cockpit}, targets{{name,az,el,r}...}, tip{x,y,z in body},
--      cmd(id, value), camera() -> LoGetCameraPosition table, set_camera(pose) -> LoSetCameraPosition, shot(name), log(row table), basis(heading,pitch,bank) -> forward, up, right,
--      keys_only / no_pose (skip strategies), lead_ticks (POSE: ticks of own speed added in front of the tip, default 1)
function M.new(cfg)
    local ids = cfg.ids or {}
    local S = {t = 0, own = nil, finished = false, mode = "NONE", results = {}, error = nil, started = false}
    local function row(ev, extra)
        local r = {kind = "CAM", ev = ev, t = S.t}
        for k, v in pairs(extra or {}) do r[k] = v end
        cfg.log(r)
    end
    -- press: command with a value (the absolute view axes); tap: command with NO value argument at all, exactly like the key it stands for (LoSetCommand(id, 0) is not the same
    -- thing for the simulator: R4F5 showed that the view commands sent with a 0 did nothing, the one-argument form is the one that changed the view in the earlier flights)
    local function press(id, value) if id then cfg.cmd(id, value) end end
    local function tap(id) if id then cfg.cmd(id) end end
    local function sleep(s) local t0 = S.t; repeat coroutine.yield() until S.t - t0 >= s end
    local function measure()
        local pose = M.rel_pose(cfg.camera(), S.own, cfg.basis)
        if not pose then return nil end
        if cfg.tip and S.own then
            local f, u, r = cfg.basis(S.own.heading, S.own.pitch or 0, S.own.bank or 0)
            local cam = cfg.camera()
            local tip = {S.own.x + cfg.tip[1] * f[1] + cfg.tip[2] * u[1] + cfg.tip[3] * r[1], S.own.y + cfg.tip[1] * f[2] + cfg.tip[2] * u[2] + cfg.tip[3] * r[2],
                S.own.z + cfg.tip[1] * f[3] + cfg.tip[2] * u[3] + cfg.tip[3] * r[3]}
            local dx, dy, dz = cam.p.x - tip[1], cam.p.y - tip[2], cam.p.z - tip[3]
            pose.d_tip = sqrt(dx * dx + dy * dy + dz * dz)
        end
        return pose
    end

    -- One axis driven by two opposite key commands: returns true when |target - q| <= tol.
    local function pulse_goto(name, getq, drive, target, tol, deadline, circular)
        local t_end = S.t + deadline
        local dead = 0
        while S.t < t_end do
            local m = measure()
            local q = m and getq(m)
            if not q then
                sleep(0.25)
            else
                local err = circular and wrap(target - q) or (target - q)
                if abs(err) <= tol then return true, m end
                local use_a = true
                if drive.sign ~= nil then use_a = (err * drive.sign) > 0 end
                local dur = drive.rate and clamp(0.75 * abs(err) / drive.rate, 0.12, 1.5) or 0.4
                local id, stop = use_a and drive.a or drive.b, use_a and drive.stop_a or drive.stop_b
                tap(id)
                sleep(dur)
                tap(stop)
                sleep(0.55)
                local m2 = measure()
                local q2 = m2 and getq(m2)
                if q2 then
                    local dq = circular and wrap(q2 - q) or (q2 - q)
                    row("PULSE", {axis = name, use_a = use_a, dur = dur, q = q, q2 = q2, target = target})
                    if abs(dq) >= (drive.min_move or 0.5) then
                        dead = 0
                        drive.sign = (use_a and dq or -dq) >= 0 and 1 or -1
                        drive.rate = abs(dq) / dur
                    else
                        dead = dead + 1
                        if dead >= 3 then row("NO_RESPONSE", {axis = name}); return false, m2 end
                    end
                end
            end
        end
        return false, measure()
    end

    -- POSE: the Export API's LoSetCameraPosition(pose), refreshed every frame (cfg.set_camera). The pose is built in the aircraft's body frame around the probe tip, so the picture is
    -- the same whatever the attitude, and moved forward by one tick of the aircraft's speed (the camera is placed from the state of the previous frame). It is probed once, first in the
    -- F2 view and then in the free camera: it is used only where LoGetCameraPosition() answers with the pose that was handed over.
    local last_pose
    local function build_pose(target)
        local own = S.own
        local f, u, r = cfg.basis(own.heading, own.pitch or 0, own.bank or 0)
        local ahead = (own.speed or 0) * (cfg.lead_ticks or 1) * clamp(S.dt_avg or 0, 0, 0.08)
        local t = cfg.tip or {5.487, 0.765, 0.765}
        local tip = {x = own.x + (t[1] + ahead) * f[1] + t[2] * u[1] + t[3] * r[1], y = own.y + (t[1] + ahead) * f[2] + t[2] * u[2] + t[3] * r[2],
            z = own.z + (t[1] + ahead) * f[3] + t[2] * u[3] + t[3] * r[3]}
        local az, el = target.az * pi / 180, target.el * pi / 180
        local cf, cr, cu = math.cos(el) * math.cos(az), math.cos(el) * math.sin(az), math.sin(el)
        local p = {x = tip.x + target.r * (cf * f[1] + cr * r[1] + cu * u[1]), y = tip.y + target.r * (cf * f[2] + cr * r[2] + cu * u[2]),
            z = tip.z + target.r * (cf * f[3] + cr * r[3] + cu * u[3])}
        local aim = target.aim or -0.1                                  -- between the coupling (at the tip) and the rim of the basket (a few decimetres behind it)
        local lx, ly, lz = tip.x + aim * f[1] - p.x, tip.y + aim * f[2] - p.y, tip.z + aim * f[3] - p.z
        local len = sqrt(lx * lx + ly * ly + lz * lz)
        lx, ly, lz = lx / len, ly / len, lz / len
        local d = ly                                                    -- world up (0,1,0) made orthogonal to the look direction
        local yx, yy, yz = -d * lx, 1 - d * ly, -d * lz
        local yl = sqrt(yx * yx + yy * yy + yz * yz)
        yx, yy, yz = yx / yl, yy / yl, yz / yl
        local zx, zy, zz = ly * yz - lz * yy, lz * yx - lx * yz, lx * yy - ly * yx     -- x cross y
        return {x = {x = lx, y = ly, z = lz}, y = {x = yx, y = yy, z = yz}, z = {x = zx, y = zy, z = zz}, p = p}
    end
    local function hold_pose(target, seconds)
        local t0 = S.t
        repeat
            last_pose = build_pose(target)
            cfg.set_camera(last_pose)
            coroutine.yield()
        until S.t - t0 >= seconds
    end
    -- how far the camera the simulator reports is from the pose handed over one tick ago: position (m) and look direction (degrees)
    local function pose_error()
        local cam = cfg.camera()
        if not (last_pose and type(cam) == "table" and type(cam.p) == "table" and type(cam.x) == "table") then return nil end
        local dx, dy, dz = cam.p.x - last_pose.p.x, cam.p.y - last_pose.p.y, cam.p.z - last_pose.p.z
        local c = cam.x.x * last_pose.x.x + cam.x.y * last_pose.x.y + cam.x.z * last_pose.x.z
        if not (finite(dx) and finite(dy) and finite(dz) and finite(c)) then return nil end
        return sqrt(dx * dx + dy * dy + dz * dz), deg(acos(clamp(c, -1, 1)))
    end
    local function try_pose(where)
        hold_pose({name = "probe", az = 60, el = 20, r = 12}, 0.9)
        local perr, derr = pose_error()
        local ok = perr ~= nil and perr < 1.0 and derr < 5
        local m = measure()
        row("POSE_PROBE", {view = where, ok = ok, pos_err = perr, dir_err = derr, d_tip = m and m.d_tip, look = m and m.look_deg})
        return ok
    end

    local function body()
        if not (type(cfg.camera) == "function" and ids.air) then row("NO_IDS", {air = ids.air}); S.error = "NO_IDS"; return end
        -- 1. the external view of the own aircraft (a camera within a few metres of the reference point is still the cockpit one)
        local m
        for _ = 1, 3 do
            tap(ids.air)
            sleep(1.6)
            m = measure()
            if m and m.r >= 6 and m.r <= 400 then break end
        end
        if not m then row("NO_CAMERA"); S.error = "NO_CAMERA"; return end
        row("ENTER", {az = m.az, el = m.el, r = m.r, d_tip = m.d_tip, look = m.look_deg})
        S.enter = m
        if m.r < 6 then
            row("NO_EXTERNAL_VIEW", {r = m.r})
            S.error = "NO_EXTERNAL_VIEW"
            if ids.cockpit then tap(ids.cockpit) end
            return
        end
        -- 2a. direct pose, when the simulator accepts it: in the F2 view and, if that ignores it, in the free camera (Ctrl+F11 "jump to free camera", then F11)
        if not cfg.keys_only and not cfg.no_pose and type(cfg.set_camera) == "function" then
            local pose_view = try_pose("F2") and "F2" or nil
            if not pose_view then
                for _, id in ipairs({ids.free_jump or false, ids.free or false}) do
                    if id then
                        tap(id)
                        sleep(1.2)
                        if try_pose("FREE") then pose_view = "FREE"; break end
                    end
                end
            end
            if pose_view then
                S.mode, S.view = "POSE", pose_view
                row("MODE", {mode = S.mode, view = pose_view})
                for _, target in ipairs(cfg.targets or {}) do
                    local t0 = S.t
                    hold_pose(target, 0.9)
                    local perr, derr = pose_error()
                    -- R4F7: the simulator once dropped the free camera back to F2 in the middle of the sequence (a view reads the cockpit camera, a later one an orbit around the
                    -- aircraft): a view whose camera is not where it was put is retried after jumping back to the free camera, twice at most; what is left is logged as it is
                    local retries = 0
                    while retries < 2 and not (perr and perr < 1.5 and derr and derr < 3) and (ids.free_jump or ids.free) do
                        retries = retries + 1
                        row("POSE_RETRY", {name = target.name, pos_err = perr, dir_err = derr, retry = retries})
                        tap(ids.free_jump or ids.free)
                        sleep(1.0)
                        hold_pose(target, 0.9)
                        perr, derr = pose_error()
                    end
                    local fin = measure()
                    local res = {name = target.name, want_az = target.az, want_el = target.el, want_r = target.r, reached_az = true, reached_el = true, reached_r = true,
                        pos_err = perr, dir_err = derr, retries = retries}
                    if fin then res.az, res.el, res.r, res.d_tip, res.look = fin.az, fin.el, fin.r, fin.d_tip, fin.look_deg end
                    res.seconds = S.t - t0
                    S.results[#S.results + 1] = res
                    row("VIEW", res)
                    cfg.shot("cam_" .. target.name)
                    hold_pose(target, 1.7)
                end
                if ids.cockpit then tap(ids.cockpit) end
                sleep(0.8)
                row("DONE", {views = #S.results, mode = S.mode, view = pose_view})
                return
            end
            if ids.free_jump or ids.free then
                -- the key / axis strategies below drive the F2 orbit camera
                tap(ids.air)
                sleep(1.6)
            end
        end
        -- 2. which way does the camera answer?
        local abs_ok, ka, ke, va, ve = false, nil, nil, 0, 0
        if ids.hor_abs and ids.ver_abs and not cfg.keys_only then
            local function at(h, v) press(ids.hor_abs, h); press(ids.ver_abs, v); sleep(0.8); return measure() end
            local a = at(0.4, 0)
            local b = at(-0.4, 0)
            local c = at(0, 0.3)
            local d = at(0, -0.3)
            if a and b and c and d then
                local sa, se = wrap(a.az - b.az) / 0.8, (c.el - d.el) / 0.6
                row("ABS_PROBE", {az_a = a.az, az_b = b.az, el_c = c.el, el_d = d.el, slope_az = sa, slope_el = se})
                if abs(sa) > 20 and abs(se) > 20 then abs_ok, ka, ke = true, sa, se end
            end
        end
        S.mode = abs_ok and "ABS" or "KEYS"
        row("MODE", {mode = S.mode})
        local az_drive = {a = ids.right, b = ids.left, stop_a = ids.stop, stop_b = ids.stop, min_move = 1.0}
        local el_drive = {a = ids.up, b = ids.down, stop_a = ids.stop, stop_b = ids.stop, min_move = 1.0}
        local r_drive = {a = ids.back, b = ids.fwd, stop_a = ids.back_stop, stop_b = ids.fwd_stop, min_move = 0.25}
        local zoom_done = false
        for index, target in ipairs(cfg.targets or {}) do
            local t0 = S.t
            local reached_az, reached_el, reached_r = false, false, false
            -- distance first (the first view may have to close 30 m), then the angles around the reference point
            if ids.fwd and ids.back and target.r then
                reached_r = pulse_goto("r", function(p) return p.r end, r_drive, target.r, 0.8, index == 1 and 24 or 10, false)
                if not reached_r and not zoom_done and ids.zin and not (r_drive.rate) then
                    -- the distance does not answer: narrow the field of view once instead (the picture is then cropped from the zoomed frame)
                    zoom_done = true
                    tap(ids.zin); sleep(1.6); tap(ids.zin_stop or ids.stop); sleep(0.6)
                    row("ZOOM_FALLBACK")
                end
            end
            if abs_ok then
                for _ = 1, 8 do
                    local mm = measure()
                    if not mm then sleep(0.3) else
                        local eaz, eel = wrap(target.az - mm.az), target.el - mm.el
                        if abs(eaz) <= 4 and abs(eel) <= 4 then reached_az, reached_el = true, true; break end
                        va = clamp(va + eaz / ka, -1, 1)
                        ve = clamp(ve + eel / ke, -1, 1)
                        press(ids.hor_abs, va); press(ids.ver_abs, ve)
                        sleep(0.75)
                    end
                end
                if not (reached_az and reached_el) and (abs(va) >= 0.98 or abs(ve) >= 0.98) then
                    -- the axis ran out of range before the view was reached: the key pulses take over from here on
                    abs_ok, S.mode = false, "ABS+KEYS"
                    row("ABS_SATURATED", {va = va, ve = ve})
                end
            end
            if not abs_ok then
                reached_el = pulse_goto("el", function(p) return p.el end, el_drive, target.el, 5, 14, false)
                reached_az = pulse_goto("az", function(p) return p.az end, az_drive, target.az, 6, 16, true)
            end
            sleep(0.7)
            local fin = measure()
            local res = {name = target.name, want_az = target.az, want_el = target.el, want_r = target.r, reached_az = reached_az, reached_el = reached_el, reached_r = reached_r}
            if fin then res.az, res.el, res.r, res.d_tip, res.look = fin.az, fin.el, fin.r, fin.d_tip, fin.look_deg end
            res.seconds = S.t - t0
            S.results[#S.results + 1] = res
            row("VIEW", res)
            cfg.shot("cam_" .. target.name)
            sleep(1.3)
        end
        -- back to the cockpit
        if ids.cockpit then tap(ids.cockpit) end
        sleep(0.8)
        row("DONE", {views = #S.results, mode = S.mode})
    end

    local co = coroutine.create(body)
    function S.abort()
        if S.finished then return end
        if ids.cockpit then tap(ids.cockpit) end
        S.finished = true
        row("ABORT", {views = #S.results})
    end
    function S.tick(t, own)
        if S.finished then return end
        if S.last_t and t > S.last_t then S.dt_avg = S.dt_avg and (0.9 * S.dt_avg + 0.1 * (t - S.last_t)) or (t - S.last_t) end
        S.last_t = t
        S.t, S.own, S.started = t, own, true
        local ok, err = coroutine.resume(co)
        if not ok then S.error = tostring(err); S.finished = true; row("ERROR", {error = S.error}); return end
        if coroutine.status(co) == "dead" then S.finished = true end
    end
    return S
end
return M
