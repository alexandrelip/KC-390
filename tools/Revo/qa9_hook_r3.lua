-- QA9 functional harness hook (isolated DCS.AMX-RefSuite-* profile ONLY): clicks FLY after the mission loads, injects the suite's mission-scripting
-- (server) script once the simulation runs, and relays that script's log rows (QA9.log / QA9.flush) into Logs/qa9-server.log.
-- Fork of p4_hook.lua (not edited). The server state has no io/os (MissionScripting sanitising), so results travel back as strings.
-- R3 (REVO) additions, all of them in the isolated profile and read-only for the aircraft and the mission:
--   * Logs/r3-radio.log: every radio subtitle (onRadioMessage) and the Player's own radio command text (onRadioCommand), with model and real time;
--   * Logs/r3-events.txt: counters the Export script polls (tanker replies "proceed to pre-contact" / "cleared contact" / "contact" / "taking fuel" ...,
--     and the Player's REFUELING / REFUELING_STOP events relayed from the server script's REFUEL_EVT rows);
--   * Logs/r3-menu-req.txt (written by the Export script) -> Logs/r3-menu.log: the radio command menu is driven through the public functions of the
--     simulator's own RadioCommandDialogsPanel (setShowMenu / selectMenuItem / toPrevMenu), the same functions the keys \ and F1..F12 end in.
local lfs = require("lfs")
local directory = lfs.writedir():gsub("\\", "/"):gsub("/+$", "")
local config = dofile(directory .. "/Scripts/p4-config.lua")
local profile = directory:match("([^/]+)$")
assert(config.profile == profile and ((config.aircraft == "AMX_M" and profile:match("^DCS%.AMX%-KC390Revo%-[%w_-]+$"))
    or (config.aircraft ~= "AMX_M" and profile:match("^DCS%.KC390%-RefSuite%-[%w_-]+$"))), "QA9 hook outside its isolated profile")
local log = assert(io.open(directory .. "/Logs/p4-hook.log", "wb"))
local server_log = assert(io.open(directory .. "/Logs/qa9-server.log", "wb"))
local radio_log = assert(io.open(directory .. "/Logs/r3-radio.log", "wb"))
local menu_log = assert(io.open(directory .. "/Logs/r3-menu.log", "wb"))
local function write(kind, text)
    log:write(string.format("P4|%.3f|%s|%s\n", DCS.getRealTime(), kind, text or "")); log:flush()
end

-- R3: counters the Export script polls. Tanker subtitles are counted only when they come from the tanker ("TANKER ..."), never from the Player's own line.
local PLAYER_NAME = (config.opts and config.opts.player_name) or "P4 probe pilot"
local WING_NAME = (config.opts and config.opts.wing_name) or "R3 Wing"
local counters = {proceed = 0, cleared = 0, contact_msg = 0, taking = 0, breakaway = 0, complete = 0, disconnect = 0, contact = 0, stop = 0, wing_contact = 0, wing_stop = 0,
    seq = 0}
local function write_counters()
    local f = io.open(directory .. "/Logs/r3-events.txt", "wb")
    if not f then return end
    counters.seq = counters.seq + 1
    local parts = {}
    for _, key in ipairs({"proceed", "cleared", "contact_msg", "taking", "breakaway", "complete", "disconnect", "contact", "stop", "wing_contact", "wing_stop", "seq"}) do
        parts[#parts + 1] = key .. "=" .. counters[key]
    end
    f:write(table.concat(parts, ";"), "\n"); f:close()
end
write_counters()
local function one_line(value) return (tostring(value):gsub("[\r\n|]", " ")) end
-- The server script reports the world events it sees as REFUEL_EVT|<mission time>|<7 or 14>|<initiator unit name>|...
local function relay_server_text(text)
    server_log:write(text, "\n"); server_log:flush()
    local changed = false
    for line in text:gmatch("[^\r\n]+") do
        local id, name = line:match("^REFUEL_EVT|[^|]*|(%d+)|([^|]*)")
        if id and name == PLAYER_NAME then
            if id == "7" then counters.contact = counters.contact + 1; changed = true
            elseif id == "14" then counters.stop = counters.stop + 1; changed = true end
        elseif id and name == WING_NAME then
            if id == "7" then counters.wing_contact = counters.wing_contact + 1; changed = true
            elseif id == "14" then counters.wing_stop = counters.wing_stop + 1; changed = true end
        end
    end
    if changed then write_counters() end
end

local function serialize(value)
    local kind = type(value)
    if kind == "string" then return string.format("%q", value) end
    if kind == "number" then
        assert(value == value and math.abs(value) < math.huge)
        return string.format("%.17g", value)
    end
    if kind == "boolean" then return tostring(value) end
    assert(kind == "table", "plain data only")
    local keys, out = {}, {"{"}
    for k in pairs(value) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) if type(a) ~= type(b) then return type(a) < type(b) end return a < b end)
    for _, k in ipairs(keys) do out[#out + 1] = "[" .. serialize(k) .. "]=" .. serialize(value[k]) .. "," end
    out[#out + 1] = "}"
    return table.concat(out)
end
local function read_file(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local text = f:read("*a"); f:close()
    return text
end

-- Prologue shared by every suite's server script.
local PROLOGUE = [[
QA9 = {rows = {}, cfg = QA9_CFG}
function QA9.log(kind, ...)
    local parts = {kind, string.format("%.2f", timer.getTime())}
    for i = 1, select('#', ...) do parts[#parts + 1] = tostring((select(i, ...))) end
    QA9.rows[#QA9.rows + 1] = table.concat(parts, "|")
end
function QA9.flush()
    if #QA9.rows == 0 then return "" end
    local text = table.concat(QA9.rows, "\n")
    QA9.rows = {}
    return text
end
function QA9.player()
    for _, side in ipairs({coalition.side.BLUE, coalition.side.RED}) do
        for _, unit in ipairs(coalition.getPlayers(side)) do if unit:isExist() then return unit end end
    end
end
function QA9.safe(label, fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then QA9.log("SERVER_ERROR", label, tostring(err)) end
    return ok, err
end
]]

local callbacks, pending_fly, injected, next_poll = {}, nil, false, 0
local function call(context, code)
    local result, status = net.dostring_in(context, code)
    return result, status
end
function callbacks.onMissionLoadEnd()
    assert(not DCS.isMultiplayer(), "QA9 harness refuses multiplayer")
    pending_fly = DCS.getRealTime() + 0.5
    write("LOAD", directory:match("([^/]+)$"))
end
local function inject()
    injected = true
    local path = directory .. "/Scripts/qa9_server.lua"
    local body = read_file(path)
    if not body then write("INJECT", "NO_SERVER_SCRIPT"); return end
    local code = "QA9_CFG = " .. serialize(config.server_cfg or {}) .. "\n" .. PROLOGUE .. "\n" .. body
    local result, status = call("server", code)
    write("INJECT", string.format("status=%s result=%s bytes=%d", tostring(status), tostring(result), #code))
end
-- R3 menu relay: the Export script appends "<seq>|<token,token,...>|<gap seconds>" lines to Logs/r3-menu-req.txt; every token is run in the GUI state, where the
-- radio command menu lives, one per gap (real seconds). Tokens: OPEN, OPEN_IF_CLOSED, CLOSE, ITEM:<n> (F<n>), BACK, MAIN, AUTO (communicator = auto), STATE. Each answer is logged.
local menu_seen, menu_next_check, menu_queue = 0, 0, {}
-- The radio command panel lives in the simulation state ("server": the native radio hook of the owner's earlier runs reads it there) - the GUI state is the fallback.
local menu_context_order = {"server", "gui"}
local PANEL_HEAD = "local P = (package and package.loaded and package.loaded['RadioCommandDialogsPanel']) or rawget(_G, 'RadioCommandDialogsPanel') if not P then return 'NO_PANEL' end "
local function panel_state() return " .. ' visible=' .. tostring(P.isVisible and P.isVisible())" end
local function menu_exec(token, request)
    local name, arg = token:match("^([%u_]+):?(.*)$")
    local body
    if name == "OPEN" then body = "local ok, e = pcall(P.setShowMenu, true) return 'ok=' .. tostring(ok) .. ' err=' .. tostring(e)" .. panel_state()
    elseif name == "CLOSE" then body = "local ok, e = pcall(P.setShowMenu, false) return 'ok=' .. tostring(ok) .. ' err=' .. tostring(e)" .. panel_state()
    elseif name == "ITEM" and tonumber(arg) then
        body = "local ok, e = pcall(P.selectMenuItem, " .. math.floor(tonumber(arg)) .. ") return 'ok=' .. tostring(ok) .. ' err=' .. tostring(e)" .. panel_state()
    elseif name == "BACK" then body = "local ok, e = pcall(P.toPrevMenu) return 'ok=' .. tostring(ok) .. ' err=' .. tostring(e)" .. panel_state()
    elseif name == "MAIN" then body = "local ok, e = pcall(P.switchToMainMenu) return 'ok=' .. tostring(ok) .. ' err=' .. tostring(e)" .. panel_state()
    elseif name == "STATE" then body = "return 'state comm=' .. tostring(P.getCommunicatorId and P.getCommunicatorId())" .. panel_state()
    elseif name == "AUTO" then
        -- the menu in auto mode, as the native intercom does on the menu key: the radio menu may then tune the transmitter to the tanker
        body = "local auto = P.COMMUNICATOR_AUTO local before = P.getCommunicatorId and P.getCommunicatorId() local ok, e = true, nil " ..
            "if auto ~= nil and P.setCommunicatorId then ok, e = pcall(P.setCommunicatorId, auto) end " ..
            "return 'auto=' .. tostring(auto) .. ' before=' .. tostring(before) .. ' ok=' .. tostring(ok) .. ' err=' .. tostring(e) .. ' after=' .. tostring(P.getCommunicatorId and P.getCommunicatorId())" .. panel_state()
    elseif name == "OPEN_IF_CLOSED" then
        body = "local was = P.isVisible and P.isVisible() local ok, e = true, nil if not was then ok, e = pcall(P.setShowMenu, true) end " ..
            "return 'was_visible=' .. tostring(was) .. ' ok=' .. tostring(ok) .. ' err=' .. tostring(e)" .. panel_state()
    else
        menu_log:write(string.format("MENU|%.2f|%.2f|%s|%s|UNKNOWN_TOKEN\n", DCS.getRealTime(), DCS.getModelTime(), request, token)); menu_log:flush()
        return
    end
    local result, status, used
    for _, context in ipairs(menu_context_order) do
        result, status = net.dostring_in(context, PANEL_HEAD .. body)
        used = context
        if result ~= "NO_PANEL" then
            -- the first context that holds the panel is the one used from now on
            menu_context_order = {context}
            break
        end
    end
    menu_log:write(string.format("MENU|%.2f|%.2f|%s|%s|%s|status=%s|state=%s\n", DCS.getRealTime(), DCS.getModelTime(), request, token, one_line(result), tostring(status), tostring(used)))
    menu_log:flush()
end
local function R3_menu_tick(now)
    if now >= menu_next_check then
        menu_next_check = now + 0.25
        local text = read_file(directory .. "/Logs/r3-menu-req.txt")
        if text then
            local index = 0
            for line in text:gmatch("[^\r\n]+") do
                index = index + 1
                if index > menu_seen then
                    menu_seen = index
                    local sequence, tokens, gap = line:match("^(%d+)|([^|]*)|?([%d%.]*)")
                    gap = tonumber(gap) or 0.9
                    local k = 0
                    for token in (tokens or ""):gmatch("[^,]+") do
                        menu_queue[#menu_queue + 1] = {at = now + k * gap, token = token, request = sequence or "?"}
                        k = k + 1
                    end
                    write("MENU_REQUEST", line)
                end
            end
        end
    end
    while menu_queue[1] and now >= menu_queue[1].at do
        local job = table.remove(menu_queue, 1)
        local ok, err = pcall(menu_exec, job.token, job.request)
        if not ok then
            menu_log:write(string.format("MENU|%.2f|%.2f|%s|%s|HOOK_ERROR %s\n", DCS.getRealTime(), DCS.getModelTime(), job.request, job.token, one_line(err))); menu_log:flush()
        end
    end
end
-- R3: numeric ids of the keyboard commands behind the radio menu (read once from the GUI state's Input tables, like the owner's earlier native pilot hook did).
local ids_done = false
local IDS_NAMES = {"iCommandToggleCommandMenu", "ICommandMenuItem1", "ICommandMenuItem2", "ICommandMenuItem3", "ICommandMenuItem4", "ICommandMenuItem5", "ICommandMenuItem6",
    "ICommandMenuItem7", "ICommandMenuItem8", "ICommandMenuItem9", "ICommandMenuItem10", "ICommandMenuSelectCurrentItem", "ICommandMenuReturn", "ICommandSwitchDialog",
    "iCommandPlaneAirRefuel", "iCommandPlaneRefuelingReadyPreContact"}
local function probe_menu_ids()
    ids_done = true
    local set = {}
    for _, name in ipairs(IDS_NAMES) do set[#set + 1] = name .. "=true" end
    local code = "local wanted = {" .. table.concat(set, ",") .. "} local found, visited = {}, {} " ..
        "local function find(values, depth) if type(values) ~= 'table' or visited[values] or depth > 6 then return end visited[values] = true " ..
        "for key, value in pairs(values) do if wanted[key] and type(value) == 'number' then found[key] = value end if type(value) == 'table' then find(value, depth + 1) end end end " ..
        "local ok, err = pcall(function() find(require('Input').getEnvTable(), 0) end) " ..
        "local out = {} for key, value in pairs(found) do out[#out + 1] = key .. '=' .. value end table.sort(out) return (ok and '' or ('ERR ' .. tostring(err) .. ' ')) .. table.concat(out, ';')"
    local result, status = net.dostring_in("gui", code)
    menu_log:write(string.format("IDS|%.2f|%.2f|%s|status=%s\n", DCS.getRealTime(), DCS.getModelTime(), one_line(result), tostring(status))); menu_log:flush()
end
function callbacks.onSimulationFrame()
    local now = DCS.getRealTime()
    if pending_fly and now >= pending_fly then
        pending_fly = nil
        local result = net.dostring_in("gui", "local b=require('BriefingDialog');b.Fly_onChange();return 'P4_FLY'")
        write("FLY", tostring(result))
    end
    if config.server and not injected then
        local model = DCS.getModelTime and DCS.getModelTime() or 0
        if model and model >= (config.server_delay_s or 2.0) then inject() end
    end
    if injected and now >= next_poll then
        next_poll = now + 0.5
        local text = call("server", "return QA9 and QA9.flush and QA9.flush() or ''")
        if type(text) == "string" and text ~= "" then relay_server_text(text) end
    end
    local ok_menu, err_menu = pcall(R3_menu_tick, now)
    if not ok_menu then write("MENU_TICK_ERROR", tostring(err_menu)) end
    if not ids_done and DCS.getModelTime and DCS.getModelTime() >= 4 then
        local ok_ids, err_ids = pcall(probe_menu_ids)
        if not ok_ids then write("IDS_ERROR", tostring(err_ids)) end
    end
end
function callbacks.onSimulationStop()
    if injected then
        local text = call("server", "return QA9 and QA9.flush and QA9.flush() or ''")
        if type(text) == "string" and text ~= "" then relay_server_text(text) end
    end
    write("STOP")
end
-- R3: radio subtitles (every tanker reply is a witness of the dialog) and the Player's own menu line.
function callbacks.onRadioMessage(message, duration)
    local text = one_line(message)
    radio_log:write(string.format("RM|%.2f|%.2f|%s|%s\n", DCS.getModelTime(), DCS.getRealTime(), one_line(duration), text)); radio_log:flush()
    if text:match("^TANKER") then
        local low = text:lower()
        local changed = false
        local function count(needle, key)
            if low:find(needle, 1, true) then counters[key] = counters[key] + 1; changed = true end
        end
        count("proceed to pre-contact", "proceed")
        count("cleared contact", "cleared")
        count("you are taking fuel", "taking")
        count("breakaway", "breakaway")
        count("transfer complete", "complete")
        if low:match(": contact%s*$") then counters.contact_msg = counters.contact_msg + 1; changed = true end
        if low:match(": disconnect%s*$") then counters.disconnect = counters.disconnect + 1; changed = true end
        if changed then write_counters() end
    end
end
function callbacks.onRadioCommand(command)
    radio_log:write(string.format("RC|%.2f|%.2f|%s\n", DCS.getModelTime(), DCS.getRealTime(), one_line(command))); radio_log:flush()
end
DCS.setUserCallbacks(callbacks)
