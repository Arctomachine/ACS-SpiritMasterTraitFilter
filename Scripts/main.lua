-- Spirit Master Hall Trait Filter entry point.
-- xLua recommends loading dependent files with require from a main script.
-- Add this mod's Scripts directory to package.path when the loader exposes the
-- current source path; otherwise use the game's configured Lua module searchers.

local function extendModuleSearchPath()
    pcall(function()
        if package == nil or type(package.path) ~= "string" then
            return
        end
        local source = nil
        if debug ~= nil and type(debug.getinfo) == "function" then
            local info = debug.getinfo(1, "S")
            source = info ~= nil and info.source or nil
        end
        if source == nil or source:sub(1, 1) ~= "@" then
            return
        end

        local scriptPath = source:sub(2):gsub("\\", "/")
        local scriptDirectory = scriptPath:match("^(.*)/[^/]+$")
        if scriptDirectory == nil then
            return
        end

        local modulePath = scriptDirectory .. "/?.lua"
        local initPath = scriptDirectory .. "/?/init.lua"
        if not package.path:find(modulePath, 1, true) then
            package.path = modulePath .. ";" .. package.path
        end
        if not package.path:find(initPath, 1, true) then
            package.path = initPath .. ";" .. package.path
        end
    end)
end

local function loadModule(app, moduleName)
    local initializer = require(moduleName)
    if type(initializer) ~= "function" then
        error("Module did not return an initializer: " .. moduleName)
    end
    initializer(app)
end

extendModuleSearchPath()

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
    local ok, err = pcall(loadModule, app, modules[i])
    if not ok then
        local message = "[SpiritMasterTraitFilter] Failed to load " .. modules[i]
            .. ": " .. tostring(err)
        pcall(function() CS.UnityEngine.Debug.LogError(message) end)
        error(message)
    end
end
