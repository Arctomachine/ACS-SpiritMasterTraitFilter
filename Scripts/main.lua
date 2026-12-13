-- Spirit Master Hall Trait Filter entry point.
-- ACS executes mod Lua through a virtual xLua chunk (for example,
-- [string "SpiritMasterTraitFilter"]), so debug.getinfo() does not provide
-- a real source path and package.path cannot be based on this script's name.
-- Resolve the installed mod directory through the game's ModsMgr API instead.

local MOD_NAME = "SpiritMasterTraitFilter"

local function getScriptsPath()
    local modData = nil
    local findOk, findError = pcall(function()
        modData = CS.ModsMgr.Instance:FindMod(MOD_NAME, nil, true)
    end)
    if not findOk or modData == nil then
        error("Could not locate installed mod through ModsMgr.FindMod: "
            .. tostring(findError))
    end

    local modPath = nil
    local pathOk, pathError = pcall(function()
        modPath = tostring(modData.Path)
    end)
    if not pathOk or modPath == nil or modPath == "" or modPath == "nil" then
        error("ModsMgr.FindMod returned no usable Path: " .. tostring(pathError))
    end

    return CS.System.IO.Path.Combine(modPath, "Scripts")
end

local function loadModule(app, scriptsPath, moduleName)
    local fileName = moduleName:match("^SpiritMasterTraitFilter%.([A-Za-z0-9_]+)$")
    if fileName == nil then
        error("Invalid module name: " .. tostring(moduleName))
    end

    local moduleDirectory = CS.System.IO.Path.Combine(
        scriptsPath, "SpiritMasterTraitFilter")
    local modulePath = CS.System.IO.Path.Combine(moduleDirectory, fileName .. ".lua")

    local source = nil
    local readOk, readError = pcall(function()
        source = CS.System.IO.File.ReadAllText(modulePath)
    end)
    if not readOk or source == nil then
        error("Could not read module file " .. tostring(modulePath)
            .. ": " .. tostring(readError))
    end

    -- xLua embeds Lua 5.1-compatible loadstring and/or load depending on the
    -- runtime build. Both compile a source string into a chunk in this LuaEnv.
    local compile = loadstring or load
    if type(compile) ~= "function" then
        error("Neither loadstring nor load is available in this xLua runtime.")
    end

    local chunk, compileError = compile(source, "@" .. tostring(modulePath))
    if type(chunk) ~= "function" then
        error("Could not compile module " .. tostring(modulePath)
            .. ": " .. tostring(compileError))
    end

    local initializer = chunk()
    if type(initializer) ~= "function" then
        error("Module did not return an initializer: " .. tostring(modulePath))
    end
    initializer(app)
end

local scriptsPath = getScriptsPath()
local app = {}
local modules = {
    "SpiritMasterTraitFilter.core",
    "SpiritMasterTraitFilter.traits",
    "SpiritMasterTraitFilter.persistence",
    "SpiritMasterTraitFilter.recruitment",
    "SpiritMasterTraitFilter.ui",
    "SpiritMasterTraitFilter.lifecycle"
}

for i = 1, #modules do
    local ok, err = pcall(loadModule, app, scriptsPath, modules[i])
    if not ok then
        local message = "[SpiritMasterTraitFilter] Failed to load " .. modules[i]
            .. ": " .. tostring(err)
        pcall(function() CS.UnityEngine.Debug.LogError(message) end)
        error(message)
    end
end

app.logInfo("Loaded all six Lua modules from " .. tostring(scriptsPath) .. ".")
