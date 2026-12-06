-- Control law of the scripted Player approach to a drogue tanker (isolated native test pilot only). It holds no simulator API: it is
-- handed the position and attitude of the Player and of the tanker and returns the three flight axes plus the radio request the
-- external driver should press, so the very same file is exercised against a simulated plant offline and flown by the Export script.
-- Axis conventions are those of the AMX validation pilots (reference_flight.lua): positive pitch pulls, positive roll increases the
-- bank, and the common throttle axis runs from -1 (maximum thrust) to +1 (idle).
local M = {}
local sin, cos, sqrt, abs = math.sin, math.cos, math.sqrt, math.abs
local PI = math.pi

local function finite(value) return type(value) == "number" and value == value and abs(value) < math.huge end
local function clamp(value, low, high)
    if value < low then return low elseif value > high then return high end
    return value
end
local function wrap(angle) return (angle + PI) % (2 * PI) - PI end
local function lowpass(previous, value, dt, tau)
    if previous == nil then return value end
    return previous + dt / (tau + dt) * (value - previous)
end
local function dot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end

-- World frame of the simulator: x north, y up, z east; heading runs clockwise from north and a positive bank lowers the right wing.
-- Returns the forward, up and right unit vectors of a body.
local function basis(heading, pitch, bank)
    local ch, sh, cp, sp, cb, sb = cos(heading), sin(heading), cos(pitch), sin(pitch), cos(bank), sin(bank)
    local forward = {cp * ch, sp, cp * sh}
    local right0 = {-sh, 0, ch}
    local up0 = {-sp * ch, cp, -sp * sh}
    local right, up = {}, {}
    for axis = 1, 3 do
        right[axis] = right0[axis] * cb - up0[axis] * sb
        up[axis] = up0[axis] * cb + right0[axis] * sb
    end
    return forward, up, right
end
M.basis = basis
function M.fuel_kg(value, capacity, units)
    if not finite(value) then return nil end
    return units == "kg" and value or value * capacity
end

local function body_point(body, offset)
    local forward, up, right = basis(body.heading, body.pitch or 0, body.bank or 0)
    return {body.x + offset[1] * forward[1] + offset[2] * up[1] + offset[3] * right[1],
        body.y + offset[1] * forward[2] + offset[2] * up[2] + offset[3] * right[2],
        body.z + offset[1] * forward[3] + offset[2] * up[3] + offset[3] * right[3]}
end

-- Where the receptacle is against the basket, in the tanker's own frame (forward, up, right): negative forward is behind the basket.
function M.relative(own, tanker, tip, basket)
    local receptacle, point = body_point(own, tip), body_point(tanker, basket)
    local delta = {receptacle[1] - point[1], receptacle[2] - point[2], receptacle[3] - point[3]}
    local forward, up, right = basis(tanker.heading, tanker.pitch or 0, tanker.bank or 0)
    return dot(delta, forward), dot(delta, up), dot(delta, right), receptacle, point
end

M.DEFAULTS = {
    tip = {5.487, 0.765, 0.765},
    pre_along = -8,
    contact_push = 1,
    acquire_s = 12,
    capture = {along = 1.5, lateral = 0.8, vertical = 0.8, rate_along = 0.6, rate_lateral = 0.4, rate_vertical = 0.4, hold_s = 3},
    intent_wait_s = 8, ready_wait_s = 8, reply_timeout_s = 30,
    -- The same menu keys mean different things as the dialog advances (request rejoin, ready pre-contact, abort rejoin), and a key is lost
    -- while the tanker is still speaking (the "proceed to pre-contact" call lasts about 11 s): after a reply the next key waits this long.
    -- The tanker also ignores "ready pre-contact" until about 30 s after "proceed" (native runs), so it is repeated every `ready_retry_s`:
    -- its answer ("cleared contact") comes within about 3 s, so a repeat can never meet an answered call.
    proceed_gap_s = 12, cleared_gap_s = 3, ready_retry_s = 15,
    contact_timeout_s = 80, fill_timeout_s = 200, break_s = 12, max_time_s = 720,
    -- R4 additions (the rest of this file is the R3 pilot): a pass that stays `pass_miss_s` beyond the basket plane (`pass_along` m) without any REFUELING event is a miss;
    -- with `switch_basket` set, the FIRST miss moves the aim to that other basket (the lateral transfer gets `switch_grace_s` of wide abort limits).
    pass_miss_s = nil, pass_along = 0.5, switch_basket = nil, switch_grace_s = 45,
    abort = {lateral = 25, vertical = 25, along = 400, speed_min = 80, speed_max = 285, bank = 0.9, pitch = 0.6}, grace_s = 6,
    -- The tank is full above this share of its capacity; a disconnect below it is retried (at most `refill_tries` times).
    fuel_capacity = 2790, full_share = 0.97, refill_tries = 3,
    -- Longitudinal: closure rate from the along error, throttle from the closure-rate error plus a slow trim integrator.
    along_k = 0.06, close_max = 2.5, close_per_m = 0.08, close_floor = 0.3, contact_close = 0.25, contact_floor = 0.12,
    thr_trim = 0.12, thr_kp = 0.05, thr_ki = 0.004, thr_lo = -0.85, thr_hi = 0.4, thr_max = 0.6,
    -- While the fuel flows the aircraft grows heavier (about a quarter in 90 s) and falls back slowly: a conservative feed-forward of
    -- thrust on the fuel taken (throttle units per kg, more thrust is more negative). The aim point is a little past the depth where the
    -- simulator connected, where the hose is compressed rather than stretched. Every tanker has its own connection depth (the KC-130
    -- connects with the tip about 1.8 m past its basket point, the KC-390 lets go about 2 m past it), so the aim follows the contact, never
    -- beyond `fill_push_max` or within `fill_stop_margin` of where an earlier early disconnect happened. The position loop is stiffer in
    -- the transfer (`fill_k`, `fill_kp`): the aim is only a metre or so from the contact, and the real AMX swung +-1 m around a deeper
    -- aim (IL-78M run) where the narrowest tanker window is about 2.5 m wide.
    fill_push = 0.7, fill_push_max = 3, fill_stop_margin = 0.8, fill_k = 0.12, fill_kp = 0.12, fill_ff = -0.00004,
    -- The vertical window of some tankers is narrow (the KC-390 lets go with the tip about 0.2 m below its basket point) and the aircraft
    -- sinks as it takes on fuel (the real AMX needed about 0.02 more nose-up stick over a full 1950 kg transfer, and the plain loop let the
    -- tip sink 0.05 m/s): during the transfer a stick feed-forward follows the fuel taken (stick per kg) and the vertical loop is stiffer.
    fill_pitch_ff = 0.00001, fill_vert_k = 0.3, fill_pitch_kv = 0.03, fill_pitch_ki = 0.002,
    -- Vertical: stick from the vertical-rate error (the AMX altitude-hold law) plus a slow integrator.
    vert_k = 0.12, vert_vmax = 1.5, pitch_trim = 0, pitch_kv = 0.02, pitch_ki = 0.0005, pitch_imax = 0.05, pitch_clamp = 0.12,
    -- Lateral: lateral rate from the lateral error, bank from the rate error, roll stick from the bank error.
    lat_k = 0.1, lat_vmax = 2, bank_per_heading = 4, bank_max = 0.14, roll_kp = 0.9, roll_kd = 0.12, roll_clamp = 0.15,
    rate_tau = 0.25, bank_tau = 0.1,
}
local function merge(base, extra)
    local result = {}
    for key, value in pairs(base) do
        if type(value) == "table" then result[key] = merge(value, nil) else result[key] = value end
    end
    for key, value in pairs(extra or {}) do
        if type(value) == "table" and type(result[key]) == "table" then result[key] = merge(result[key], value)
        else result[key] = value end
    end
    return result
end

local STAGES = {ACQUIRE = true, APPROACH = true, PRECONTACT = true, CONTACT = true, FILL = true, BREAK = true, DONE = true, ABORT = true}

function M.new(config)
    local cfg = merge(M.DEFAULTS, config)
    assert(type(cfg.basket) == "table" and finite(cfg.basket[1]) and finite(cfg.basket[2]) and finite(cfg.basket[3]),
        "The tanker basket point is required")
    local s = {stage = "ACQUIRE", thr_i = cfg.thr_trim, pitch_i = 0, contact = false, retries = 0, refills = 0, contacts_seen = 0, stops_seen = 0}
    local out = {pitch = 0, roll = 0, rudder = 0, throttle = cfg.thr_trim, stage = "ACQUIRE"}

    local function enter(stage, now)
        assert(STAGES[stage])
        -- Leaving the transfer keeps the extra thrust the heavier aircraft needs in the trim integrator.
        if s.stage == "FILL" and stage ~= "FILL" then
            s.thr_i = clamp(s.thr_i + (s.fill_ff or 0), cfg.thr_lo, cfg.thr_hi)
            s.pitch_i = clamp(s.pitch_i + (s.fill_pff or 0), -cfg.pitch_imax, cfg.pitch_imax)
            s.fill_ff, s.fill_pff, s.fill_fuel0 = 0, 0, nil
        end
        s.stage, s.stage_t, s.steady = stage, now, nil
        if stage == "CONTACT" then s.pass_t = nil end
        if stage == "FILL" then s.fill_ff, s.fill_pff, s.fill_fuel0, s.hold_contact = 0, 0, s.fuel_kg, nil end
        if stage == "PRECONTACT" then s.pre_t = s.pre_t or now end
    end
    local function neutral(reason)
        s.stage = "ABORT"
        out.pitch, out.roll, out.rudder, out.throttle, out.stage = cfg.pitch_trim, 0, 0, s.thr_i, "ABORT"
        out.done = out.done or {ok = false, reason = reason}
        return out
    end
    local function captured(along, up, right, target, now)
        local c = cfg.capture
        local good = abs(along - target) < c.along and abs(up) < c.vertical and abs(right) < c.lateral and
            abs(s.along_rate or 9) < c.rate_along and abs(s.up_rate or 9) < c.rate_vertical and abs(s.right_rate or 9) < c.rate_lateral
        if not good then s.steady = nil; return false end
        s.steady = s.steady or now
        return now - s.steady >= c.hold_s
    end

    -- input: time, own{x,y,z,heading,pitch,bank,speed,adi_bank}, tanker{x,y,z,heading,pitch,bank}, events{contact,stop}, fuel (optional)
    function s.step(input)
        local own, tanker, events = input.own, input.tanker, input.events or {}
        local now = input.time
        for _, field in ipairs({"x", "y", "z", "heading", "pitch", "bank", "speed"}) do
            if not finite(own[field]) then return neutral("MISSING_OWN_" .. field) end
        end
        for _, field in ipairs({"x", "y", "z", "heading"}) do
            if not finite(tanker[field]) then return neutral("MISSING_TANKER_" .. field) end
        end
        if not finite(now) or (s.last_t and now < s.last_t) then return neutral("CLOCK") end
        if s.stage == "ABORT" then return out end
        local dt = s.last_t and now - s.last_t or 0
        if s.last_t and dt < 0.02 then out.key = nil; return out end
        s.start_t = s.start_t or now
        if s.pending_basket then
            cfg.basket, s.pending_basket = s.pending_basket, nil
            s.grace_t, s.last_along = now, nil
            s.contact, s.hold_contact, s.pass_t = false, nil, nil
            enter("APPROACH", now)
        end

        local along, up, right = M.relative(own, tanker, cfg.tip, cfg.basket)
        local roll_angle = finite(own.adi_bank) and own.adi_bank or own.bank
        if dt > 0 and dt <= 0.5 and s.last_along then
            s.along_rate = lowpass(s.along_rate, (along - s.last_along) / dt, dt, cfg.rate_tau)
            s.up_rate = lowpass(s.up_rate, (up - s.last_up) / dt, dt, cfg.rate_tau)
            s.right_rate = lowpass(s.right_rate, (right - s.last_right) / dt, dt, cfg.rate_tau)
            s.bank_rate = lowpass(s.bank_rate, (roll_angle - s.last_bank) / dt, dt, cfg.bank_tau)
            s.pitch_rate = lowpass(s.pitch_rate, (own.pitch - s.last_pitch) / dt, dt, cfg.bank_tau)
        else
            s.along_rate, s.up_rate, s.right_rate, s.bank_rate, s.pitch_rate = nil, nil, nil, nil, nil
        end
        s.last_t, s.last_along, s.last_up, s.last_right, s.last_bank, s.last_pitch = now, along, up, right, roll_angle, own.pitch
        local along_rate, up_rate, right_rate, bank_rate = s.along_rate or 0, s.up_rate or 0, s.right_rate or 0, s.bank_rate or 0

        local limit = cfg.abort
        -- The first seconds may show a start transient (the simulator starts the aircraft untrimmed): wider position limits then.
        local scale = (now - s.start_t < cfg.grace_s or (s.grace_t and now - s.grace_t < cfg.switch_grace_s)) and 3 or 1
        if abs(right) > limit.lateral * scale or abs(up) > limit.vertical * scale or abs(along) > limit.along or own.speed < limit.speed_min or
            own.speed > limit.speed_max or abs(own.bank) > limit.bank or abs(own.pitch) > limit.pitch then
            return neutral("DIVERGED")
        end
        if now - s.start_t > cfg.max_time_s then return neutral("TIMEOUT") end
        if not s.stage_t then enter("ACQUIRE", now); s.hold_along = along end

        -- Contact evidence: the driver's counters of the receiver's own REFUELING and REFUELING_STOP events (one line each in the
        -- simulator log), or, failing that, the fuel gauge rising. Every counter is consumed once, so a reconnection counts again.
        local contact_count, stop_count = tonumber(events.contact_count) or 0, tonumber(events.stop_count) or 0
        local new_contact, new_stop = contact_count > s.contacts_seen, stop_count > s.stops_seen
        s.contacts_seen, s.stops_seen = math.max(s.contacts_seen, contact_count), math.max(s.stops_seen, stop_count)
        if new_stop and s.stage == "BREAK" then s.stop_t = now end
        if finite(input.fuel) then
            local share = input.fuel <= 1.5 and input.fuel or input.fuel / cfg.fuel_capacity
            s.fuel_share, s.fuel_kg = share, share * cfg.fuel_capacity
            s.fuel_floor = s.fuel_floor and math.min(s.fuel_floor, share) or share
            if share - s.fuel_floor > 0.012 and not s.contact then new_contact = true end
        end
        if new_contact and s.stage ~= "ACQUIRE" and s.stage ~= "BREAK" and s.stage ~= "DONE" and not s.contact then
            s.contact, s.contact_t = true, now
            enter("FILL", now)
        end

        -- Stage machine.
        local target, close = cfg.pre_along, 0
        local stage = s.stage
        out.key = nil
        -- R4: the tanker took the receiver back to pre-contact ("return pre-contact"): the dialog is at "ready pre-contact" again, so the next PRECONTACT sends READY.
        local return_pre = tonumber(events.return_pre_count)
        if return_pre and return_pre > (s.return_pre_seen or 0) then
            s.return_pre_seen = return_pre
            if s.radio == "CLEARED" or s.radio == "READIED" then
                s.radio, s.radio_t, s.reply_t = "ASKED", now, now - cfg.proceed_gap_s
                s.proceed_base = (tonumber(events.proceed_count) or 1) - 1
                s.radio_resets = (s.radio_resets or 0) + 1
            end
        end
        if stage == "ACQUIRE" then
            target = s.hold_along
            close = clamp(cfg.along_k * (target - along), -1, 1)
            if now - s.stage_t >= cfg.acquire_s then enter("APPROACH", now) end
        elseif stage == "APPROACH" then
            local remaining = target - along
            close = clamp(cfg.along_k * remaining, -1.5, math.min(cfg.close_max, cfg.close_per_m * remaining + cfg.close_floor))
            if captured(along, up, right, target, now) then
                enter("PRECONTACT", now)
            end
        elseif stage == "PRECONTACT" then
            close = clamp(cfg.along_k * (target - along), -0.5, 0.5)
            local proceed_count, cleared_count = tonumber(events.proceed_count), tonumber(events.cleared_count)
            if proceed_count and cleared_count then
                -- The driver reports the tanker's replies. A key is only sent for the state of the dialog the replies show: request
                -- rejoin (answered by "proceed to pre-contact"), then ready pre-contact (answered by "cleared contact"); once cleared,
                -- the same key would abort the rejoin, so a missed pass or an early disconnect is retried without any call.
                local radio = s.radio or "IDLE"
                if radio == "CLEARED" then enter("CONTACT", now)
                elseif radio == "IDLE" then
                    s.radio, s.radio_t, s.proceed_base, s.reply_t = "ASKED", now, proceed_count, nil; out.key = "INTENT"
                elseif radio == "ASKED" then
                    if proceed_count > (s.proceed_base or 0) then
                        s.reply_t = s.reply_t or now
                        if now - s.reply_t >= cfg.proceed_gap_s then
                            s.radio, s.radio_t, s.cleared_base, s.reply_t = "READIED", now, cleared_count, nil; out.key = "READY"
                        end
                    elseif now - s.radio_t >= cfg.reply_timeout_s then s.radio_t, s.proceed_base = now, proceed_count; out.key = "INTENT" end
                elseif cleared_count > (s.cleared_base or 0) then
                    s.reply_t = s.reply_t or now
                    if now - s.reply_t >= cfg.cleared_gap_s then s.radio, s.reply_t = "CLEARED", nil; enter("CONTACT", now) end
                elseif now - s.radio_t >= cfg.ready_retry_s then s.radio_t, s.cleared_base = now, cleared_count; out.key = "READY" end
            elseif not s.intent_t then s.intent_t = now; out.key = "INTENT"
            elseif not s.ready_t and now - s.intent_t >= cfg.intent_wait_s then s.ready_t = now; out.key = "READY"
            elseif s.ready_t and now - s.ready_t >= cfg.ready_wait_s then enter("CONTACT", now) end
            if abs(along - target) > 6 or abs(right) > 2.5 or abs(up) > 2.5 then enter("APPROACH", now) end
        elseif stage == "CONTACT" then
            target = cfg.contact_push
            local remaining = target - along
            if remaining > 0 then close = clamp(cfg.close_per_m * remaining + cfg.contact_floor, cfg.contact_floor, cfg.contact_close)
            else close = clamp(0.15 * remaining, -0.5, 0) end
            if abs(right)>0.15 or abs(up)>0.15 then close=math.min(close,0) end
            if along > cfg.pass_along then s.pass_t = s.pass_t or now end
            local missed = cfg.pass_miss_s ~= nil and s.pass_t ~= nil and now - s.pass_t >= cfg.pass_miss_s
            if missed and cfg.switch_basket and not s.switched then
                -- No REFUELING event although the tip went through the basket point: aim at the other basket (taken over at the next step).
                s.switched, s.pending_basket, s.misses = true, cfg.switch_basket, (s.misses or 0) + 1
                s.intent_t, s.ready_t = now - cfg.intent_wait_s, nil
            elseif along > cfg.contact_push + 3 or now - s.stage_t > cfg.contact_timeout_s or missed then
                -- A pass that makes no contact: back off to the pre-contact point, ask for it again and make another pass.
                s.retries = s.retries + 1
                if s.retries > 3 then return neutral(now - s.stage_t > cfg.contact_timeout_s and "NO_CONTACT_TIMEOUT" or "NO_CONTACT") end
                s.intent_t, s.ready_t = now - cfg.intent_wait_s, nil
                enter("APPROACH", now)
            end
        elseif stage == "FILL" then
            s.hold_contact = s.hold_contact or along
            target = math.min(cfg.fill_push_max, s.hold_contact + cfg.fill_push, s.stop_limit or math.huge)
            close = clamp(cfg.fill_k * (target - along), -0.6, 0.6)
            if new_stop then
                if s.fuel_share and s.fuel_share < cfg.full_share and s.refills < cfg.refill_tries then
                    -- An early disconnect: back to the pre-contact point, ask for it again and make the contact once more, holding
                    -- shallower than where this tanker let go.
                    s.refills = s.refills + 1
                    s.stop_limit = math.max(s.hold_contact, along - cfg.fill_stop_margin)
                    s.contact, s.contact_t, s.fuel_floor = false, nil, s.fuel_share
                    s.intent_t, s.ready_t = now - cfg.intent_wait_s, nil
                    enter("APPROACH", now)
                else
                    s.stop_t = now
                    enter("BREAK", now)
                end
            elseif cfg.stop_at_goal and s.fuel_share and s.fuel_share >= cfg.full_share and s.fill_fuel0 and
                s.fuel_kg-s.fill_fuel0 >= 0.02*cfg.fuel_capacity and now-(s.contact_t or now) >= 15 then
                enter("BREAK", now)
            elseif now - s.stage_t > cfg.fill_timeout_s then enter("BREAK", now) end
        elseif stage == "BREAK" then
            target = -30
            close = -2
            if now - s.stage_t >= cfg.break_s then
                enter("DONE", now)
                -- A transfer that ended before the tank was full is reported as such, not as refuelled.
                local short = s.fuel_share ~= nil and s.fuel_share < cfg.full_share
                local reason = (s.contact or s.stop_t) and (s.stop_t and (short and "INCOMPLETE" or "REFUELED") or "NO_STOP") or "NO_CONTACT"
                out.done = {ok = s.stop_t ~= nil and not short, reason = reason, refills = s.refills}
            end
        else
            target = -30
            close = clamp(cfg.along_k * (target - along), -1, 1)
        end

        local lateral_target, vertical_target = 0, 0
        -- Throttle: the closure rate is the relative speed along the tanker. While fuel flows the extra weight needs more thrust
        -- (a feed-forward on the fuel taken since the contact), which the trim integrator would otherwise only follow with a lag.
        local rate_error = along_rate - close
        if dt > 0 and dt <= 0.5 then s.thr_i = clamp(s.thr_i + cfg.thr_ki * rate_error * dt, cfg.thr_lo, cfg.thr_hi) end
        if s.stage == "FILL" and s.fill_fuel0 and s.fuel_kg then s.fill_ff = cfg.fill_ff * math.max(0, s.fuel_kg - s.fill_fuel0) end
        local kp = s.stage == "FILL" and cfg.fill_kp or cfg.thr_kp
        out.throttle = clamp(s.thr_i + (s.fill_ff or 0) + kp * rate_error, -1, cfg.thr_max)
        -- Pitch: the receptacle is held on the basket line.
        local up_error = up - vertical_target
        local vert_k, pitch_kv, pitch_ki = cfg.vert_k, cfg.pitch_kv, cfg.pitch_ki
        if s.stage == "FILL" then
            vert_k, pitch_kv, pitch_ki = cfg.fill_vert_k, cfg.fill_pitch_kv, cfg.fill_pitch_ki
            if s.fill_fuel0 and s.fuel_kg then s.fill_pff = cfg.fill_pitch_ff * math.max(0, s.fuel_kg - s.fill_fuel0) end
        end
        local up_wanted = clamp(-vert_k * up_error, -cfg.vert_vmax, cfg.vert_vmax)
        if dt > 0 and dt <= 0.5 then s.pitch_i = clamp(s.pitch_i - pitch_ki * up_error * dt, -cfg.pitch_imax, cfg.pitch_imax) end
        out.pitch = clamp(cfg.pitch_trim + s.pitch_i + (s.fill_pff or 0) + pitch_kv * (up_wanted - up_rate) - (cfg.pitch_kd or 0) * (s.pitch_rate or 0), -cfg.pitch_clamp, cfg.pitch_clamp)
        if cfg.pitch_attitude_kp then
            s.pitch_target = s.pitch_target or own.pitch
            if dt > 0 and dt <= 0.5 then
                s.pitch_target = clamp(s.pitch_target + (cfg.pitch_vs_ki or 0.0014)*(up_wanted-up_rate)*dt, -0.25, 0.38)
            end
            out.pitch = clamp(cfg.pitch_attitude_kp*(s.pitch_target-own.pitch) - (cfg.pitch_rate_kd or 0.85)*(s.pitch_rate or 0), -cfg.pitch_clamp, cfg.pitch_clamp)
        end
        -- Roll: lateral error to lateral rate to bank.
        local lateral_error = right - lateral_target
        local lateral_wanted = clamp(-cfg.lat_k * lateral_error, -cfg.lat_vmax, cfg.lat_vmax)
        local speed = math.max(own.speed, 100)
        local bank_wanted = clamp(cfg.bank_per_heading * (lateral_wanted - right_rate) / speed, -cfg.bank_max, cfg.bank_max)
        if dt>0 and dt<=0.5 then s.roll_i=clamp((s.roll_i or 0)+(cfg.roll_ki or 0)*(bank_wanted-roll_angle)*dt,-0.15,0.15) end
        out.roll = clamp(cfg.roll_kp * (bank_wanted - roll_angle) - cfg.roll_kd * bank_rate + (s.roll_i or 0), -cfg.roll_clamp, cfg.roll_clamp)
        if cfg.helicopter then
            s.heli_pitch_target=s.heli_pitch_target or own.pitch
            s.heli_collective=s.heli_collective or cfg.thr_trim
            if dt>0 and dt<=0.5 then
                s.heli_pitch_target=clamp(s.heli_pitch_target-0.0005*(close-along_rate)*dt,-0.3,0.3)
                s.heli_collective=clamp(s.heli_collective+0.005*(up_wanted-up_rate)*dt,-1,1)
            end
            out.pitch=clamp(4*(s.heli_pitch_target-own.pitch)-0.85*(s.pitch_rate or 0),-0.5,0.5)
            out.throttle=clamp(s.heli_collective+0.08*(up_wanted-up_rate),-1,1)
        end
        out.rudder = 0
        if cfg.helicopter then out.rudder=clamp(1.5*wrap(tanker.heading-own.heading),-0.5,0.5) end
        out.stage = s.stage
        out.status = {stage = s.stage, along = along, up = up, right = right, along_rate = along_rate, up_rate = up_rate,
            right_rate = right_rate, target_along = target, close = close, thr_i = s.thr_i, pitch_i = s.pitch_i,
            bank_wanted = bank_wanted, bank = roll_angle, bank_rate = bank_rate, contact = s.contact, switched = s.switched and 1 or 0, misses = s.misses or 0}
        return out
    end
    return s
end
return M
