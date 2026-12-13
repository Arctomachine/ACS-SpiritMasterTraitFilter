-- Spirit Master Hall Trait Filter (Lua-only)
-- Uses the game's existing Wnd_ZhaoLanWindow and FairyGUI recruit list.
-- No C# assembly or build step is required.

local MOD_NAME = "SpiritMasterTraitFilter"
local mod = GameMain:GetMod(MOD_NAME)
if mod == nil then
    mod = GameMain:NewMod(MOD_NAME)
end

local NO_TRAIT = { id = "__no_trait__", label = "No trait" }


local state = {
    wnd = nil,
    list = nil,
    records = {},
    statesByCard = {},
    available = {},
    selected = {},
    favorites = {},
    mode = "AND",
    panelOpen = false,
    root = nil,
    filterButton = nil,
    filterButtonLabel = nil,
    panel = nil,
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
    featureRegistryLoaded = false,
    lastSyncStatus = nil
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

local function normalizeLabel(value)
    local text = tostring(value or ""):lower()
    text = text:gsub("[^%w]+", " ")
    text = text:gsub("%s+", " ")
    text = text:gsub("^%s+", "")
    text = text:gsub("%s+$", "")
    return text
end

local saveFavorites

local function isTraitFavorite(trait)
    if trait == nil then return false end
    if state.favorites[trait.id] == true then return true end

    -- Migrate the two default favorites created by versions 0.1–0.8.
    -- The saved keys were fixed IDs; the current UI uses game feature IDs.
    local label = normalizeLabel(trait.label)
    if label == "dragon blood" and state.favorites.dragon_blood then return true end
    if label == "demon blood" and state.favorites.demon_blood then return true end
    return false
end

local function setTraitFavorite(trait)
    if trait == nil then return end
    if isTraitFavorite(trait) then
        state.favorites[trait.id] = nil
        local label = normalizeLabel(trait.label)
        if label == "dragon blood" then state.favorites.dragon_blood = nil end
        if label == "demon blood" then state.favorites.demon_blood = nil end
    else
        state.favorites[trait.id] = true
    end
    saveFavorites()
end

local function loadFeatureRegistry()
    local definitions = nil
    local ok = pcall(function()
        definitions = NpcMgr.FeatureMgr:GetMapFeatureDefs()
    end)
    if not ok or definitions == nil then
        return false
    end

    local normalType = nil
    pcall(function()
        normalType = CS.XiaWorld.g_emFeatureType.Normal
    end)

    local registry = {}
    local function addDefinition(key, definition)
        if key == nil or definition == nil then return end
        local id = tostring(key)
        local featureType = safeGet(definition, "Type")
        if normalType ~= nil and featureType ~= normalType then
            return
        end

        local displayName = safeGet(definition, "DisplayName")
        local label = displayName ~= nil and tostring(displayName) or id
        if label == "" then label = id end
        registry[id] = { id = id, label = label }
    end

    -- ACS FeatureMgr returns a map of feature ID -> feature definition.
    local pairsOk = pcall(function()
        for key, definition in pairs(definitions) do
            addDefinition(key, definition)
        end
    end)

    -- Fall back to the .NET dictionary enumerator on xLua builds where pairs()
    -- does not expose the generic dictionary.
    if not pairsOk or next(registry) == nil then
        pcall(function()
            local enumerator = definitions:GetEnumerator()
            while enumerator:MoveNext() do
                local current = enumerator.Current
                addDefinition(safeGet(current, "Key"), safeGet(current, "Value"))
            end
        end)
    end

    if next(registry) == nil then
        return false
    end

    state.featureRegistry = registry
    state.featureRegistryLoaded = true
    local count = 0
    for _ in pairs(registry) do count = count + 1 end
    logInfo("Loaded " .. tostring(count) .. " normal feature definitions from NpcMgr.FeatureMgr.")
    return true
end

local function detectTraits(npc)
    -- ACS Lua mods commonly read npc.FeatureList directly; other scripts use
    -- npc.PropertyMgr.FeatureList. Try both because xLua exposure varies.
    local featureList = safeGet(npc, "FeatureList")
    if featureList == nil then
        local propertyMgr = safeGet(npc, "PropertyMgr")
        featureList = safeGet(propertyMgr, "FeatureList")
    end
    if featureList == nil then
        return {}, {}, false
    end

    local rawFeatures = {}
    local count = tonumber(safeGet(featureList, "Count"))
    local indexReadOk = count ~= nil
    if count ~= nil then
        for i = 0, count - 1 do
            local ok, feature = pcall(function()
                return featureList[i]
            end)
            if ok and feature ~= nil then
                rawFeatures[#rawFeatures + 1] = feature
            else
                indexReadOk = false
                break
            end
        end
    end

    -- Fallback to the .NET enumerator when the indexer isn't exposed.
    if not indexReadOk then
        rawFeatures = {}
        local enumOk = pcall(function()
            local enumerator = featureList:GetEnumerator()
            while enumerator:MoveNext() do
                rawFeatures[#rawFeatures + 1] = enumerator.Current
            end
        end)
        if not enumOk or (#rawFeatures == 0 and (count or 0) > 0) then
            rawFeatures = {}
            pcall(function()
                for _, feature in pairs(featureList) do
                    rawFeatures[#rawFeatures + 1] = feature
                end
            end)
        end
    end

    if (count or 0) > 0 and #rawFeatures == 0 then
        return {}, {}, false
    end

    local found = {}
    local featureNames = {}
    local hasNormalFeature = false
    for i = 1, #rawFeatures do
        local rawName = safeGet(rawFeatures[i], "Name")
        if rawName ~= nil then
            local featureId = tostring(rawName)
            featureNames[#featureNames + 1] = featureId
            local option = state.featureRegistry[featureId]

            -- If the registry is not available yet, retain the discovered
            -- ID as a temporary fallback label rather than guessing.
            if option == nil and not state.featureRegistryLoaded then
                option = { id = featureId, label = featureId }
                state.featureRegistry[featureId] = option
            end

            if option ~= nil then
                found[featureId] = true
                hasNormalFeature = true
            end
        end
    end

    if not hasNormalFeature then
        found[NO_TRAIT.id] = true
    end
    return found, featureNames, true
end

local function isEffectivelyVisible(object)
    local current = object
    local depth = 0
    while current ~= nil and depth < 40 do
        if safeGet(current, "visible") == false then
            return false
        end
        current = safeGet(current, "parent")
        depth = depth + 1
    end
    return true
end

local function getCurrentWindow()
    -- ACS reports window lifecycle through _Event.WindowEvent. Keep the actual
    -- window instance supplied by that event instead of resolving its class by
    -- a hard-coded CS namespace (which is not exposed on every ACS build).
    local wnd = state.eventWnd
    if wnd ~= nil and state.eventShowing then
        local showing = safeGet(wnd, "isShowing")
        if showing ~= false then
            return wnd
        end
    end
    return nil
end

local function getRecruitList(wnd)
    local ui = safeGet(wnd, "UIInfo")
    if ui == nil then
        return nil, "window.UIInfo is nil"
    end
    local outer = safeGet(ui, "m_n355")
    if outer == nil then
        return nil, "window.UIInfo.m_n355 is nil"
    end
    local list = safeGet(outer, "m_n355")
    if list == nil then
        return nil, "window.UIInfo.m_n355.m_n355 is nil"
    end
    return list, nil
end

local function getNpcArray(wnd)
    local list = safeGet(wnd, "_shownpclist")
    if list == nil then
        return nil, "window._shownpclist is nil"
    end

    local count = tonumber(safeGet(list, "Count"))
    if count == 0 then
        return {}, nil
    end

    -- First use the List<T> indexer. ACS uses zero-based C# list indices.
    local result = {}
    local indexed = count ~= nil
    if count ~= nil then
        for i = 0, count - 1 do
            local ok, npc = pcall(function()
                return list[i]
            end)
            if not ok or npc == nil then
                indexed = false
                break
            end
            result[#result + 1] = npc
        end
        if indexed and #result == count then
            return result, nil
        end
    end

    -- xLua does not expose every generic List<T> indexer consistently.
    -- Try the .NET enumerator before pairs(), and verify the expected count.
    result = {}
    local enumOk = pcall(function()
        local enumerator = list:GetEnumerator()
        while enumerator:MoveNext() do
            result[#result + 1] = enumerator.Current
        end
    end)
    if enumOk and #result > 0 and (count == nil or #result == count) then
        return result, nil
    end

    result = {}
    local pairsOk = pcall(function()
        for _, npc in pairs(list) do
            result[#result + 1] = npc
        end
    end)
    if pairsOk and (count == nil or #result == count) then
        return result, nil
    end

    return nil, "could not enumerate window._shownpclist (Count=" .. tostring(count)
        .. ", enumerator=" .. tostring(enumOk) .. ", pairs=" .. tostring(pairsOk)
        .. ", items=" .. tostring(#result) .. ")"
end

local function getNpcId(npc)
    local id = safeGet(npc, "ID")
    if id == nil then
        id = safeGet(npc, "Id")
    end
    return id
end

local function updateRecordFromCard(record, card, npc)
    local npcId = getNpcId(npc)
    if record ~= nil and record.npcId ~= npcId and record.hasApplied then
        -- FairyGUI may recycle a list item for a different NPC. Undo our previous
        -- visibility/position writes before taking the new card's baseline.
        safeSet(card, "visible", record.originalLocalVisible)
        safeSet(card, "y", record.baseY)
    end

    local localVisible = safeGet(card, "visible") ~= false
    local effectiveVisible = isEffectivelyVisible(card)
    local currentY = tonumber(safeGet(card, "y")) or 0

    if record == nil or record.npcId ~= npcId then
        local traits, featureNames, featureRead = detectTraits(npc)
        return {
            card = card,
            npc = npc,
            npcId = npcId,
            traits = traits,
            featureNames = featureNames,
            featureRead = featureRead,
            baseVisible = effectiveVisible,
            originalLocalVisible = localVisible,
            baseY = currentY,
            lastAppliedVisible = localVisible,
            lastAppliedEffectiveVisible = effectiveVisible,
            lastAppliedY = currentY,
            hasApplied = false,
            hasAppliedY = false
        }
    end

    record.npc = npc
    local traits, featureNames, featureRead = detectTraits(npc)
    record.traits = traits
    record.featureNames = featureNames
    record.featureRead = featureRead

    -- Preserve the game's own Age/Gender/search visibility changes. A visibility
    -- value that differs from our last write is treated as an upstream change.
    if not record.hasApplied or localVisible ~= record.lastAppliedVisible then
        record.originalLocalVisible = localVisible
        record.baseVisible = effectiveVisible
    elseif effectiveVisible ~= record.lastAppliedEffectiveVisible then
        record.baseVisible = effectiveVisible
    end

    if not record.hasAppliedY or math.abs(currentY - record.lastAppliedY) > 1 then
        record.baseY = currentY
    end
    return record
end

local function notifyLayoutChanged(list)
    if list == nil then
        return
    end
    pcall(function()
        list:SetBoundsChangedFlag()
    end)
    pcall(function()
        list:EnsureBoundsCorrect()
    end)
    local parent = safeGet(list, "parent")
    if parent ~= nil then
        pcall(function()
            parent:SetBoundsChangedFlag()
        end)
        pcall(function()
            parent:EnsureBoundsCorrect()
        end)
    end
end

local function logSyncStatus(status)
    if state.lastSyncStatus ~= status then
        state.lastSyncStatus = status
        logWarning("Recruit-list sync: " .. tostring(status))
    end
end

local function syncCards(wnd)
    local list, listError = getRecruitList(wnd)
    if list == nil then
        logSyncStatus(listError or "FairyGUI recruit list is unavailable")
        return false
    end

    local npcs, npcError = getNpcArray(wnd)
    if npcs == nil then
        logSyncStatus(npcError or "candidate NPC list is unavailable")
        return false
    end

    local itemCount = tonumber(safeGet(list, "numItems"))
    if itemCount == nil then
        logSyncStatus("recruit GList.numItems is unavailable (numChildren="
            .. tostring(safeGet(list, "numChildren")) .. ", NPCs=" .. tostring(#npcs) .. ")")
        return false
    end
    if itemCount ~= #npcs then
        logSyncStatus("GList.numItems=" .. tostring(itemCount)
            .. ", GList.numChildren=" .. tostring(safeGet(list, "numChildren"))
            .. ", _shownpclist.Count/read=" .. tostring(#npcs))
        return false
    end

    if itemCount == 0 then
        for card, record in pairs(state.statesByCard) do
            safeSet(card, "visible", record.originalLocalVisible)
            safeSet(card, "y", record.baseY)
        end
        state.records = {}
        state.statesByCard = {}
        state.available = {}
        state.list = list
        if state.lastSyncStatus ~= nil then
            logInfo("Recruit-list sync recovered: 0 candidate cards.")
            state.lastSyncStatus = nil
        end
        return true
    end

    local records = {}
    for i = 0, itemCount - 1 do
        local ok, card = safeCall(list, "GetChildAt", i)
        if not ok or card == nil then
            logSyncStatus("GList:GetChildAt(" .. tostring(i) .. ") failed"
                .. " (numItems=" .. tostring(itemCount)
                .. ", numChildren=" .. tostring(safeGet(list, "numChildren")) .. ")")
            return false
        end
        local npc = npcs[i + 1]
        if npc == nil then
            logSyncStatus("NPC entry " .. tostring(i + 1) .. " is nil")
            return false
        end

        local previous = state.statesByCard[card]
        local record = updateRecordFromCard(previous, card, npc)
        records[#records + 1] = record
        state.statesByCard[card] = record
    end

    state.list = list
    state.records = records
    if state.lastSyncStatus ~= nil then
        logInfo("Recruit-list sync recovered: " .. tostring(#records) .. " candidate cards.")
        state.lastSyncStatus = nil
    end
    return true
end

local function recalculateAvailability()
    local previous = state.available
    local available = {}
    for i = 1, #state.records do
        local record = state.records[i]
        if record.baseVisible then
            for featureId, _ in pairs(record.traits) do
                available[featureId] = true
            end
        end
    end

    local changed = false
    for featureId, _ in pairs(previous) do
        if not available[featureId] then
            changed = true
            break
        end
    end
    if not changed then
        for featureId, _ in pairs(available) do
            if not previous[featureId] then
                changed = true
                break
            end
        end
    end
    state.available = available

    local optionMap = { [NO_TRAIT.id] = NO_TRAIT }
    for featureId, option in pairs(state.featureRegistry) do
        if available[featureId] or state.selected[featureId] or isTraitFavorite(option) then
            optionMap[featureId] = option
        end
    end

    local visibleTraits = { NO_TRAIT }
    local keys = {}
    for featureId, _ in pairs(optionMap) do
        if featureId ~= NO_TRAIT.id then
            keys[#keys + 1] = featureId
        end
    end
    table.sort(keys, function(a, b)
        local left = tostring(optionMap[a].label):lower()
        local right = tostring(optionMap[b].label):lower()
        if left == right then return a < b end
        return left < right
    end)
    for i = 1, #keys do
        visibleTraits[#visibleTraits + 1] = optionMap[keys[i]]
    end

    local optionsChanged = #visibleTraits ~= #state.visibleTraits
    if not optionsChanged then
        for i = 1, #visibleTraits do
            if state.visibleTraits[i].id ~= visibleTraits[i].id then
                optionsChanged = true
                break
            end
        end
    end
    state.visibleTraits = visibleTraits

    if not state.featureScanLogged then
        state.featureScanLogged = true
        local readCount = 0
        local unique = {}
        for i = 1, #state.records do
            local record = state.records[i]
            if record.featureRead then
                readCount = readCount + 1
                for j = 1, #(record.featureNames or {}) do
                    unique[record.featureNames[j]] = true
                end
            end
        end
        local names = {}
        for name, _ in pairs(unique) do names[#names + 1] = name end
        table.sort(names)
        logInfo("Read NPC FeatureList for " .. tostring(readCount) .. "/" .. tostring(#state.records)
            .. " recruits. Feature IDs: " .. table.concat(names, ", "))
    end

    return changed or optionsChanged
end

local function hasSelection()
    for _, selected in pairs(state.selected) do
        if selected then
            return true
        end
    end
    return false
end

local function matches(traits, featureRead)
    if not hasSelection() or not featureRead then
        -- Do not hide a candidate on the basis of missing/unreadable trait data.
        return true
    end
    if state.mode == "OR" then
        for traitId, selected in pairs(state.selected) do
            if selected and traits[traitId] then
                return true
            end
        end
        return false
    end
    for traitId, selected in pairs(state.selected) do
        if selected and not traits[traitId] then
            return false
        end
    end
    return true
end

local function applyFilter()
    if state.list == nil then
        return
    end

    local visibleRecords = {}
    for i = 1, #state.records do
        local record = state.records[i]
        local show = record.baseVisible and matches(record.traits, record.featureRead)
        safeSet(record.card, "visible", show)
        record.lastAppliedVisible = show
        record.lastAppliedEffectiveVisible = isEffectivelyVisible(record.card)
        record.hasApplied = true
        if show then
            visibleRecords[#visibleRecords + 1] = record
        end
    end

    local layout = safeGet(state.list, "layout")
    local layoutName = tostring(layout)
    local automaticLayout = layout ~= nil and layoutName ~= "None" and layoutName ~= "0"

    if not automaticLayout then
        if not hasSelection() then
            for i = 1, #state.records do
                local record = state.records[i]
                safeSet(record.card, "y", record.baseY)
                record.lastAppliedY = record.baseY
                record.hasAppliedY = true
            end
        else
            table.sort(visibleRecords, function(a, b)
                return a.baseY < b.baseY
            end)
            local nextY = 0
            if #visibleRecords > 0 then
                nextY = visibleRecords[1].baseY
            end
            for i = 1, #visibleRecords do
                local record = visibleRecords[i]
                safeSet(record.card, "y", nextY)
                record.lastAppliedY = nextY
                record.hasAppliedY = true
                local height = tonumber(safeGet(record.card, "height")) or 0
                nextY = nextY + math.max(height, 1) + 8
            end
            for i = 1, #state.records do
                local record = state.records[i]
                if not record.lastAppliedVisible then
                    safeSet(record.card, "y", record.baseY)
                    record.lastAppliedY = record.baseY
                    record.hasAppliedY = true
                end
            end
        end
    end

    notifyLayoutChanged(state.list)
end

local function restoreCards()
    for card, record in pairs(state.statesByCard) do
        safeSet(card, "visible", record.originalLocalVisible)
        safeSet(card, "y", record.baseY)
    end
    notifyLayoutChanged(state.list)
    state.records = {}
    state.statesByCard = {}
    state.list = nil
    state.available = {}
end

local function favoriteFilePath()
    if state.favoritesPath ~= nil then
        return state.favoritesPath
    end
    local rootPath = CS.UnityEngine.Application.persistentDataPath
    state.favoritesPath = CS.System.IO.Path.Combine(rootPath, "SpiritMasterTraitFilter.favorites")
    return state.favoritesPath
end

saveFavorites = function()
    local ids = {}
    for traitId, isFavorite in pairs(state.favorites) do
        if isFavorite then
            ids[#ids + 1] = traitId
        end
    end
    table.sort(ids)
    pcall(function()
        CS.System.IO.File.WriteAllText(favoriteFilePath(), table.concat(ids, "\n"))
    end)
end

local function loadFavorites()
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

    if not loaded then
        state.favorites.dragon_blood = true
        state.favorites.demon_blood = true
        saveFavorites()
    end
end

local function removeFromRoot(object)
    if state.root ~= nil and object ~= nil then
        pcall(function()
            state.root:RemoveChild(object)
        end)
    end
end

local function setTextStyle(text, size, color)
    safeSet(text, "fontsize", size)
    safeSet(text, "color", color)
    safeSet(text, "UBBEnabled", true)
    safeSet(text, "verticalAlign", CS.FairyGUI.VertAlignType.Middle)
end

local function addText(parent, content, x, y, w, h, size, color, onClick)
    local text = CS.FairyGUI.GTextField()
    text.text = content
    setTextStyle(text, size, color)
    text:SetXY(x, y)
    text:SetSize(w, h)
    text.touchable = onClick ~= nil
    parent:AddChild(text)
    if onClick ~= nil then
        text.onClick:Add(function(context)
            onClick()
        end)
    end
    return text
end

local function addClickTarget(parent, x, y, w, h, onClick)
    -- GTextField.onClick does not reliably receive pointer input in this
    -- FairyGUI setup. Use a transparent GGraph hit target, like the working
    -- AND/OR controls, layered above the text.
    local graph = CS.FairyGUI.GGraph()
    local transparentLine = CS.UnityEngine.Color(0, 0, 0, 0)
    local transparentFill = CS.UnityEngine.Color(0, 0, 0, 0.01)
    graph:DrawRect(w, h, 0, transparentLine, transparentFill)
    graph:SetXY(x, y)
    graph.touchable = true
    graph.onClick:Add(function(context)
        onClick()
    end)
    parent:AddChild(graph)
    return graph
end

local function logFirstControlClick(kind, traitId)
    if not state.firstControlClickLogged then
        state.firstControlClickLogged = true
        logInfo("First trait control click received: " .. tostring(kind) .. " " .. tostring(traitId))
    end
end

local function logFilterResult()
    local visible = 0
    for i = 1, #state.records do
        if state.records[i].lastAppliedVisible then visible = visible + 1 end
    end
    local selected = {}
    for traitId, enabled in pairs(state.selected) do
        if enabled then selected[#selected + 1] = traitId end
    end
    table.sort(selected)
    logInfo("Trait filter applied: mode=" .. tostring(state.mode)
        .. " selected=" .. table.concat(selected, ",")
        .. " visible=" .. tostring(visible) .. "/" .. tostring(#state.records))
end

local function addButton(parent, text, x, y, w, h, onClick, active)
    local line = CS.UnityEngine.Color(0.65, 0.53, 0.36, 1)
    local fill
    if active then
        fill = CS.UnityEngine.Color(0.30, 0.23, 0.15, 0.98)
    else
        fill = CS.UnityEngine.Color(0.12, 0.10, 0.085, 0.98)
    end
    local graph = CS.FairyGUI.GGraph()
    graph:DrawRect(w, h, 1, line, fill)
    graph:SetXY(x, y)
    graph.touchable = true
    parent:AddChild(graph)
    graph.onClick:Add(function(context)
        onClick()
    end)
    local label = addText(parent, text, x + 3, y, w - 6, h, 12,
        CS.UnityEngine.Color(0.92, 0.88, 0.78, 1), nil)
    label.touchable = false
    return graph
end

local function destroyPanel()
    removeFromRoot(state.panel)
    state.panel = nil
    state.panelOpen = false
end

local function refreshPanel()
    if not state.panelOpen or state.root == nil then
        return
    end
    removeFromRoot(state.panel)
    state.panel = nil

    local panelWidth = 278
    local panelHeight = 352
    local rootWidth = tonumber(safeGet(state.root, "width")) or 1280
    local rootHeight = tonumber(safeGet(state.root, "height")) or 720
    local x = math.max(12, rootWidth - panelWidth - 22)
    local y = math.max(70, math.min(rootHeight - panelHeight - 14, 142))

    local panel = CS.FairyGUI.GComponent()
    panel.name = "SpiritMasterTraitFilter.Panel"
    panel:SetSize(panelWidth, panelHeight)
    panel:SetXY(x, y)
    panel.opaque = true
    state.root:AddChild(panel)
    state.panel = panel

    local background = CS.FairyGUI.GGraph()
    background:DrawRect(panelWidth, panelHeight, 1,
        CS.UnityEngine.Color(0.62, 0.49, 0.30, 1),
        CS.UnityEngine.Color(0.075, 0.065, 0.055, 0.97))
    panel:AddChild(background)

    addText(panel, "Spirit Master Hall — Trait filter", 12, 8, 252, 24, 14,
        CS.UnityEngine.Color(0.96, 0.87, 0.66, 1), nil)
    addText(panel, "Match selected traits:", 13, 35, 122, 22, 12,
        CS.UnityEngine.Color(0.82, 0.79, 0.72, 1), nil)

    addButton(panel, "AND", 146, 34, 52, 23, function()
        state.mode = "AND"
        applyFilter()
        refreshPanel()
    end, state.mode == "AND")
    addButton(panel, "OR", 204, 34, 52, 23, function()
        state.mode = "OR"
        applyFilter()
        refreshPanel()
    end, state.mode == "OR")

    addText(panel, "Features from current recruits; star to keep an absent feature visible.",
        13, 61, 252, 18, 10, CS.UnityEngine.Color(0.66, 0.63, 0.57, 1), nil)

    for i = 1, #state.visibleTraits do
        local trait = state.visibleTraits[i]
        local traitId = trait.id
        local selected = state.selected[traitId] == true
        local favorite = isTraitFavorite(trait)
        local available = state.available[traitId] == true
        local rowY = 84 + (i - 1) * 25
        local checkText = selected and "[x] " or "[ ] "
        local labelColor
        if available then
            labelColor = CS.UnityEngine.Color(0.91, 0.88, 0.81, 1)
        else
            labelColor = CS.UnityEngine.Color(0.43, 0.41, 0.38, 1)
        end

        addText(panel, checkText .. trait.label, 14, rowY, 218, 23, 12, labelColor, nil)

        local starColor = favorite and CS.UnityEngine.Color(0.98, 0.78, 0.25, 1)
            or CS.UnityEngine.Color(0.58, 0.55, 0.49, 1)
        addText(panel, favorite and "★" or "☆", 237, rowY, 26, 23, 15, starColor, nil)

        -- Every trait remains selectable. Availability only changes the
        -- label color; it must not disable the checkbox or the filter.
        addClickTarget(panel, 12, rowY, 220, 23, function()
            logFirstControlClick("checkbox", traitId)
            if state.selected[traitId] then
                state.selected[traitId] = nil
            else
                state.selected[traitId] = true
            end
            applyFilter()
            logFilterResult()
            refreshPanel()
        end)

        addClickTarget(panel, 235, rowY, 30, 23, function()
            logFirstControlClick("favorite", traitId)
            setTraitFavorite(trait)
            applyFilter()
            refreshPanel()
        end)
    end

    local availableCount = 0
    for featureId, isAvailable in pairs(state.available) do
        if isAvailable and featureId ~= NO_TRAIT.id then
            availableCount = availableCount + 1
        end
    end
    addText(panel, "Live features: " .. tostring(availableCount),
        14, 315, 115, 25, 10, CS.UnityEngine.Color(0.68, 0.65, 0.59, 1), nil)
    addButton(panel, "Clear", 145, 315, 55, 25, function()
        state.selected = {}
        applyFilter()
        refreshPanel()
    end, false)
    addButton(panel, "Close", 207, 315, 58, 25, function()
        destroyPanel()
        if state.filterButtonLabel ~= nil then
            state.filterButtonLabel.text = "Traits filter  ▾"
        end
    end, false)
end

local function ensureFilterButton()
    if state.root == nil or state.filterButton ~= nil then
        return
    end
    local rootWidth = tonumber(safeGet(state.root, "width")) or 1280
    local rootHeight = tonumber(safeGet(state.root, "height")) or 720
    local buttonWidth = 154
    local buttonHeight = 30
    local x = math.max(12, rootWidth - buttonWidth - 24)
    local y = math.max(42, rootHeight * 0.085)

    local background = CS.FairyGUI.GGraph()
    background.name = "SpiritMasterTraitFilter.Button"
    background:DrawRect(buttonWidth, buttonHeight, 1,
        CS.UnityEngine.Color(0.67, 0.53, 0.34, 1),
        CS.UnityEngine.Color(0.12, 0.10, 0.08, 0.96))
    background:SetXY(x, y)
    background.touchable = true
    state.root:AddChild(background)
    background.onClick:Add(function(context)
        state.panelOpen = not state.panelOpen
        if state.panelOpen then
            refreshPanel()
            if state.filterButtonLabel ~= nil then
                state.filterButtonLabel.text = "Traits filter  ▴"
            end
        else
            destroyPanel()
            if state.filterButtonLabel ~= nil then
                state.filterButtonLabel.text = "Traits filter  ▾"
            end
        end
    end)

    local label = addText(state.root, "Traits filter  ▾", x + 4, y, buttonWidth - 8,
        buttonHeight, 13, CS.UnityEngine.Color(0.94, 0.89, 0.80, 1), nil)
    state.filterButton = background
    state.filterButtonLabel = label
end

local function removeFilterButton()
    removeFromRoot(state.filterButton)
    removeFromRoot(state.filterButtonLabel)
    state.filterButton = nil
    state.filterButtonLabel = nil
    destroyPanel()
end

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
            logInfo("Spirit Master Hall detected; preparing the filter control.")
        end
        state.root = CS.FairyGUI.GRoot.inst
        state.records = {}
        state.statesByCard = {}
        state.list = nil
        state.available = {}
        state.visibleTraits = { NO_TRAIT }
        state.featureScanLogged = false
        state.lastSyncStatus = nil
        state.selected = {}
        state.mode = "AND"
        state.nextScan = 0
        state.panelOpen = false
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

    ensureFilterButton()

    local now = CS.UnityEngine.Time.unscaledTime
    if now < state.nextScan then
        return
    end
    state.nextScan = now + 0.40

    if syncCards(wnd) then
        local availabilityChanged = recalculateAvailability()
        applyFilter()
        if state.panelOpen and availabilityChanged then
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
    pcall(leaveHall)
end
