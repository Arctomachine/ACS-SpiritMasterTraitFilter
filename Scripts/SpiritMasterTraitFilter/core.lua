-- Core state and low-level helpers.
-- Module initializer receives the shared application context from Scripts/main.lua.
return function(app)
-- Spirit Master Hall Trait Filter (Lua-only)
-- Uses the game's existing Wnd_ZhaoLanWindow and FairyGUI recruit list.
-- No C# assembly or build step is required.

local MOD_NAME = "SpiritMasterTraitFilter"
local mod = GameMain:GetMod(MOD_NAME)
if mod == nil then
    mod = GameMain:NewMod(MOD_NAME)
end

local NO_TRAIT = { id = "__no_trait__", label = "No trait" }

-- Exclude feature IDs that are not presented as recruit-card traits.
-- NoHair appears in NPC.FeatureList but is not shown on the Hall recruit cards.
local CARD_FILTER_EXCLUDED_FEATURES = { NoHair = true }


local state = {
    wnd = nil,
    list = nil,
    records = {},
    statesByCard = {},
    available = {},
    selected = {},
    favorites = {},
    mode = "AND",
    panelOpen = true,
    panelNeedsInitialRender = false,
    root = nil,
    panel = nil,
    panelBody = nil,
    panelExpandedHeight = 0,
    settingsPath = nil,
    rowControls = {},
    nextScan = 0,
    lastError = nil,
    favoritesPath = nil,
    wndType = nil,
    eventWnd = nil,
    eventShowing = false,
    privateAccessReady = false,
    loggedWindowEvents = {},
    loggedWindowEventCount = 0,
    stepLogged = false,
    windowLogged = false,
    rootLogged = false,
    firstControlClickLogged = false,
    visibleTraits = { NO_TRAIT },
    featureScanLogged = false,
    featureRegistry = {},
    hiddenFeatureIds = {},
    featureRegistryLoaded = false,
    restoreCountPending = false,
    lastSyncStatus = nil,
    sourceNpcs = nil,
    lastAppliedNpcs = nil,
    filteredCount = 0,
    traitViewport = nil,
    traitScrollLabel = nil,
    traitScrollIndex = 0,
    traitVisibleRows = 1,
    traitScrollTrack = nil,
    traitScrollThumb = nil,
    traitScrollTrackHeight = 0,
    traitScrollDragging = false,
    traitScrollDragOffset = 0,
    panelX = nil,
    panelY = nil,
    panelDragging = false,
    panelDragMoved = false,
    panelDragPointerX = nil,
    panelDragPointerY = nil,
    panelDragOriginX = nil,
    panelDragOriginY = nil
}

local function logInfo(message)
    pcall(function()
        CS.UnityEngine.Debug.Log("[SpiritMasterTraitFilter] " .. tostring(message))
    end)
end

local function logWarning(message)
    pcall(function()
        CS.UnityEngine.Debug.LogWarning("[SpiritMasterTraitFilter] " .. tostring(message))
    end)
end

local function safeGet(object, member)
    if object == nil then
        return nil
    end
    local ok, value = pcall(function()
        return object[member]
    end)
    if ok then
        return value
    end
    return nil
end

local function safeSet(object, member, value)
    if object == nil then
        return false
    end
    local ok = pcall(function()
        object[member] = value
    end)
    return ok
end

local function safeCall(object, method, argument)
    if object == nil then
        return false, nil
    end
    local ok, result = pcall(function()
        return object[method](object, argument)
    end)
    return ok, result
end

local function isTrueValue(value)
    if value == true then return true end
    local text = tostring(value or ""):lower()
    return text == "true" or text == "1"
end


    app.mod = mod
    app.state = state
    app.NO_TRAIT = NO_TRAIT
    app.CARD_FILTER_EXCLUDED_FEATURES = CARD_FILTER_EXCLUDED_FEATURES
    app.logInfo = logInfo
    app.logWarning = logWarning
    app.safeGet = safeGet
    app.safeSet = safeSet
    app.safeCall = safeCall
    app.isTrueValue = isTrueValue
end
