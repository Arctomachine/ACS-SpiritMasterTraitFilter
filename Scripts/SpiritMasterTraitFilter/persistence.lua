-- Persistent favorites and panel open/closed preference.
-- Module initializer receives the shared application context from Scripts/main.lua.
return function(app)
local state = app.state
local logWarning = app.logWarning
local saveFavorites

local function favoriteFilePath()
    if state.favoritesPath ~= nil then
        return state.favoritesPath
    end
    local rootPath = CS.UnityEngine.Application.persistentDataPath
    state.favoritesPath = CS.System.IO.Path.Combine(rootPath, "SpiritMasterTraitFilter.favorites")
    return state.favoritesPath
end

local function settingsFilePath()
    if state.settingsPath ~= nil then
        return state.settingsPath
    end
    local rootPath = CS.UnityEngine.Application.persistentDataPath
    state.settingsPath = CS.System.IO.Path.Combine(rootPath, "SpiritMasterTraitFilter.settings")
    return state.settingsPath
end

local function savePanelState()
    local value = state.panelOpen and "open" or "closed"
    local ok, err = pcall(function()
        CS.System.IO.File.WriteAllText(settingsFilePath(), value)
    end)
    if not ok then
        logWarning("Could not save filter-panel state: " .. tostring(err))
    end
    return ok
end

local function loadPanelState()
    -- Preserve the previous default (expanded) only when no setting has ever
    -- been saved. Thereafter the last user choice wins on every Hall opening.
    state.panelOpen = true
    local loaded = false
    pcall(function()
        local path = settingsFilePath()
        if CS.System.IO.File.Exists(path) then
            local value = tostring(CS.System.IO.File.ReadAllText(path) or "")
                :lower():gsub("%s+", "")
            if value == "closed" or value == "false" or value == "0" then
                state.panelOpen = false
            elseif value == "open" or value == "true" or value == "1" then
                state.panelOpen = true
            end
            loaded = true
        end
    end)
    if not loaded then
        savePanelState()
    end
end

saveFavorites = function()
    local ids = {}
    for traitId, isFavorite in pairs(state.favorites) do
        if isFavorite then
            ids[#ids + 1] = traitId
        end
    end
    table.sort(ids)
    local ok, err = pcall(function()
        CS.System.IO.File.WriteAllText(favoriteFilePath(), table.concat(ids, "\n"))
    end)
    if not ok then
        logWarning("Could not save favorites: " .. tostring(err))
    end
    return ok
end

local function loadFavorites()
    state.favorites = {}
    local loaded = false
    pcall(function()
        local path = favoriteFilePath()
        if CS.System.IO.File.Exists(path) then
            local contents = CS.System.IO.File.ReadAllText(path)
            for id in string.gmatch(tostring(contents), "[^\r\n]+") do
                if id ~= "" then
                    state.favorites[id] = true
                end
            end
            loaded = true
        end
    end)

    -- Earlier builds silently seeded these two legacy keys as defaults.
    -- Remove only those keys; explicit favorites stored under real feature IDs remain.
    local hadLegacyDefaults = state.favorites.dragon_blood == true
        or state.favorites.demon_blood == true
    state.favorites.dragon_blood = nil
    state.favorites.demon_blood = nil
    if hadLegacyDefaults then
        saveFavorites()
    elseif not loaded then
        -- Do not seed any favorites on a clean installation.
        state.favorites = {}
    end
end


local function isTraitFavorite(trait)
    return trait ~= nil and state.favorites[trait.id] == true
end

local function setTraitFavorite(trait)
    if trait == nil then return false, false end
    if isTraitFavorite(trait) then
        state.favorites[trait.id] = nil
    else
        state.favorites[trait.id] = true
    end
    local saved = saveFavorites()
    return isTraitFavorite(trait), saved
end

    app.favoriteFilePath = favoriteFilePath
    app.settingsFilePath = settingsFilePath
    app.savePanelState = savePanelState
    app.loadPanelState = loadPanelState
    app.loadFavorites = loadFavorites
    app.saveFavorites = saveFavorites
    app.isTraitFavorite = isTraitFavorite
    app.setTraitFavorite = setTraitFavorite
end
