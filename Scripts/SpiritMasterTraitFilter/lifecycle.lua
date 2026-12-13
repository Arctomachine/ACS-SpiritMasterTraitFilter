-- Mod event registration, Hall lifecycle, diagnostics, and ticking.
-- Module initializer receives the shared application context from Scripts/main.lua.
return function(app)
local state = app.state
local mod = app.mod
local safeGet = app.safeGet
local logInfo = app.logInfo
local logWarning = app.logWarning
local loadFavorites = app.loadFavorites
local loadPanelState = app.loadPanelState
local loadFeatureRegistry = app.loadFeatureRegistry
local getCurrentWindow = app.getCurrentWindow
local syncCandidates = app.syncCandidates
local recalculateAvailability = app.recalculateAvailability
local applyFilter = app.applyFilter
local restoreCards = app.restoreCards
local refreshPanel = app.refreshPanel
local removeFilterButton = app.removeFilterButton
local savePanelState = app.savePanelState

local function writeDebugDump()
    local path = CS.System.IO.Path.Combine(CS.UnityEngine.Application.persistentDataPath,
        "SpiritMasterTraitFilter-debug.txt")
    local lines = { "Spirit Master Hall Trait Filter debug dump" }
    for i = 1, #state.records do
        local record = state.records[i]
        lines[#lines + 1] = "Card " .. tostring(i) .. " NPC=" .. tostring(record.npcId)
        lines[#lines + 1] = "  featureListRead=" .. tostring(record.featureRead)
        for j = 1, #(record.featureNames or {}) do
            lines[#lines + 1] = "  feature=" .. tostring(record.featureNames[j])
        end
        local traits = {}
        for traitId, _ in pairs(record.traits) do
            traits[#traits + 1] = traitId
        end
        table.sort(traits)
        lines[#lines + 1] = "  traits=" .. table.concat(traits, ", ")
    end
    pcall(function()
        CS.System.IO.File.WriteAllText(path, table.concat(lines, "\n"))
    end)
    logInfo("Debug dump: " .. tostring(path))
end

local function leaveHall()
    restoreCards()
    removeFilterButton()
    state.wnd = nil
    state.eventWnd = nil
    state.eventShowing = false
    state.panelNeedsInitialRender = false
    state.root = nil
end

local function updateHall()
    local wnd = getCurrentWindow()
    if wnd == nil then
        if state.wnd ~= nil then
            leaveHall()
        end
        return
    end

    if state.wnd ~= wnd then
        if state.wnd ~= nil then
            leaveHall()
        end
        state.wnd = wnd
        if not state.windowLogged then
            state.windowLogged = true
            logInfo("Spirit Master Hall detected; preparing the filter panel.")
        end
        state.root = CS.FairyGUI.GRoot.inst
        state.records = {}
        state.statesByCard = {}
        state.list = nil
        state.available = {}
        state.sourceNpcs = nil
        state.lastAppliedNpcs = nil
        state.filteredCount = 0
        state.traitScrollIndex = 0
        state.visibleTraits = { NO_TRAIT }
        state.featureScanLogged = false
        state.lastSyncStatus = nil
        state.selected = {}
        state.mode = "AND"
        state.nextScan = 0
        state.panelNeedsInitialRender = true
    end

    if state.root == nil then
        state.root = CS.FairyGUI.GRoot.inst
    end
    if state.root == nil then
        if not state.rootLogged then
            state.rootLogged = true
            logWarning("FairyGUI GRoot.inst is not available yet; waiting for the UI root.")
        end
        return
    end

    if not state.featureRegistryLoaded then
        loadFeatureRegistry()
    end

    local now = CS.UnityEngine.Time.unscaledTime
    if now < state.nextScan then
        return
    end
    state.nextScan = now + 0.40

    if syncCandidates(wnd) then
        local availabilityChanged = recalculateAvailability()
        applyFilter()
        if state.panelNeedsInitialRender or availabilityChanged then
            state.panelNeedsInitialRender = false
            refreshPanel()
        end
    end
end

function mod:OnInit()
    -- Use the game's standard WindowEvent hook. Other ACS Lua mods use the
    -- global g_emEvent enum; CS.XiaWorld.g_emEvent is retained as a fallback.
    local eventMod = GameMain:GetMod("_Event")
    local eventKind = nil
    pcall(function()
        eventKind = g_emEvent.WindowEvent
    end)
    if eventKind == nil then
        pcall(function()
            eventKind = CS.XiaWorld.g_emEvent.WindowEvent
        end)
    end

    if eventMod ~= nil and eventKind ~= nil then
        local eventOk, eventError = pcall(function()
            eventMod:RegisterEvent(eventKind, self.OnWindowEvent, self)
        end)
        if eventOk then
            logInfo("Registered ACS WindowEvent listener.")
        else
            logWarning("WindowEvent registration failed: " .. tostring(eventError))
        end
    else
        logWarning("Could not register WindowEvent: _Event or g_emEvent.WindowEvent is unavailable.")
    end

    loadFavorites()
    loadPanelState()
    loadFeatureRegistry()
    logInfo("Loaded Lua-only trait filter. Waiting for the Spirit Master Hall.")
end

function mod:OnWindowEvent(thing, objects)
    -- With RegisterEvent(eventKind, self.OnWindowEvent, self), ACS invokes
    -- this as a bound method with (self, thing, objects). Do not include an
    -- additional event-id parameter here; doing so shifts objects to nil.
    if not state.firstWindowEventLogged then
        state.firstWindowEventLogged = true
        logInfo("WindowEvent callback received its first invocation.")
    end
    if objects == nil then
        logWarning("WindowEvent callback received a nil payload.")
        return
    end

    -- ACS WindowEvent payload: objects[0] is the window and objects[1] is
    -- 1 when shown, 0 when hidden. ToString() is the pattern used by other
    -- working ACS mods and does not require the class to be in the CS proxy.
    local window = safeGet(objects, 0)
    if window == nil then
        return
    end

    local showValue = safeGet(objects, 1)
    local isShown = (tonumber(showValue) == 1) or (showValue == true)
    local windowName = ""
    pcall(function()
        windowName = tostring(window:ToString())
    end)

    if windowName:find("Wnd_ZhaoLanWindow", 1, true) ~= nil then
        if isShown then
            state.eventWnd = window
            state.eventShowing = true

            -- Resolve private access from the live instance's CLR type. This
            -- avoids hard-coding a namespace that the Lua CS bridge may not
            -- expose in a particular game build.
            if not state.privateAccessReady then
                local typeOk, windowType = pcall(function()
                    return window:GetType()
                end)
                if typeOk and windowType ~= nil then
                    state.wndType = windowType
                    local privateOk, privateError = pcall(function()
                        xlua.private_accessible(windowType)
                    end)
                    if privateOk then
                        state.privateAccessReady = true
                        logInfo("Private access enabled for the live recruitment window type.")
                    else
                        logWarning("Could not enable private access on the live window type: " .. tostring(privateError))
                    end
                else
                    logWarning("Could not read the recruitment window runtime type.")
                end
            end

            if not state.windowLogged then
                state.windowLogged = true
                logInfo("Detected Spirit Master Hall through WindowEvent: " .. windowName)
            end
        else
            state.eventWnd = nil
            state.eventShowing = false
            logInfo("Spirit Master Hall hidden.")
        end
        return
    end

    -- Keep a small sample of other names in the log in case this game's
    -- recruitment window uses a renamed class.
    if state.loggedWindowEventCount < 12 and state.loggedWindowEvents[windowName] ~= true then
        state.loggedWindowEvents[windowName] = true
        state.loggedWindowEventCount = state.loggedWindowEventCount + 1
        logInfo("WindowEvent observed: " .. windowName .. " shown=" .. tostring(isShown))
    end
end

local function onModTick(_)
    if not state.stepLogged then
        state.stepLogged = true
        logInfo("OnStep callback is running.")
    end
    local ok, err = pcall(function()
        if CS.UnityEngine.Input.GetKeyDown(CS.UnityEngine.KeyCode.F9) then
            writeDebugDump()
        end
        updateHall()
    end)
    if not ok then
        local message = tostring(err)
        if state.lastError ~= message then
            state.lastError = message
            logWarning(message)
        end
    end
end

-- OnStep is the recurring lifecycle callback used by ACS Lua mods.
-- Keep OnRender as a harmless compatibility fallback for loaders that expose it.
function mod:OnStep(dt)
    onModTick(dt)
end

function mod:OnRender(dt)
    onModTick(dt)
end

function mod:OnExit()
    pcall(savePanelState)
    pcall(leaveHall)
end


    -- Lifecycle hooks are attached to the existing ACS mod object above.
end
