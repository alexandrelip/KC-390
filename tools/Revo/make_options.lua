-- Writes private options.lua for DCS.KC390-RefSuite-* profiles (windowed 2-D, VR off, upscaling off).
local source, destination, width, height = arg[1], arg[2], tonumber(arg[3]), tonumber(arg[4])
assert(source and destination and width and height, "usage: make_options.lua <source> <destination> <width> <height>")
local receiver, path = arg[5], destination:gsub("\\", "/")
assert((receiver == "AMX_M" and path:match("/DCS%.AMX%-KC390Revo%-[%w_-]+/Config/options%.lua$"))
    or (receiver ~= "AMX_M" and path:match("/DCS%.KC390%-RefSuite%-[%w_-]+/Config/options%.lua$")), "Destination outside isolated receiver profile")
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
local options = read(source, "options")
options.graphics = options.graphics or {}; options.graphics.width = width; options.graphics.height = height
options.graphics.aspect = width / height; options.graphics.fullScreen = false; options.graphics.multiMonitorSetup = "1camera"
options.graphics.Upscaling = "OFF"; options.graphics.maxFPS = 30; options.graphics.preloadRadius = 10000
options.VR = options.VR or {}; options.VR.enable = false
options.difficulty = options.difficulty or {}; options.difficulty.easyCommunication = true
options.miscellaneous = options.miscellaneous or {}; options.miscellaneous.launcher = false
local text = "options = " .. literal(options) .. "\n"; assert(loadstring(text))
local file = assert(io.open(destination, "wb")); file:write(text); file:close()
print("OPTIONS_WRITTEN")
