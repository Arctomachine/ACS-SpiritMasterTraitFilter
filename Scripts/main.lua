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

local saveFavorites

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

local function loadFeatureRegistry()
    local definitions = nil
    local ok = pcall(function()
        definitions = NpcMgr.FeatureMgr:GetMapFeatureDefs()
    end)
    if not ok or definitions == nil then
        return false
    end

    local registry = {}
    local processedDefinitions = {}
    local hiddenFeatureIds = {}
    local hiddenInUiCount = 0
    local unnamedCount = 0
    local excludedCount = 0
    local nonNormalCount = 0

    local normalType = nil
    pcall(function()
        normalType = CS.XiaWorld.g_emFeatureType.Normal
    end)

    local function addDefinition(key, definition)
        if key == nil or definition == nil then return end
        local id = tostring(key)
        if processedDefinitions[id] then return end
        processedDefinitions[id] = true

        -- HideInUI is the game's explicit signal that a feature is not shown
        -- in the normal UI. Record it before considering any feature category.
        local hideInUi = safeGet(definition, "HideInUI")
        if isTrueValue(hideInUi) then
            hiddenFeatureIds[id] = true
            hiddenInUiCount = hiddenInUiCount + 1
            return
        end

        -- NoHair is present in NPC.FeatureList but is not rendered as a
        -- recruit-card trait. Keep this explicit card-specific exception.
        if CARD_FILTER_EXCLUDED_FEATURES[id] then
            excludedCount = excludedCount + 1
            return
        end

        local featureType = safeGet(definition, "Type")
        if normalType ~= nil and featureType ~= nil and featureType ~= normalType then
            nonNormalCount = nonNormalCount + 1
        end

        local displayName = safeGet(definition, "DisplayName")
        local label = (displayName ~= nil and tostring(displayName) ~= "")
            and tostring(displayName) or id

        registry[id] = {
            id = id,
            label = label,
            featureType = featureType
        }
        if displayName == nil or tostring(displayName) == "" then
            unnamedCount = unnamedCount + 1
        end
    end

    -- Read via pairs where supported, then always merge the .NET enumerator.
    -- Some xLua dictionary adapters expose only part of the definitions to pairs().
    pcall(function()
        for key, definition in pairs(definitions) do
            addDefinition(key, definition)
        end
    end)

    local enumeratorOk, enumeratorError = pcall(function()
        local enumerator = definitions:GetEnumerator()
        while enumerator:MoveNext() do
            local current = enumerator.Current
            addDefinition(safeGet(current, "Key"), safeGet(current, "Value"))
        end
    end)

    if next(registry) == nil then
        if not enumeratorOk then
            logWarning("Could not enumerate NpcMgr.FeatureMgr definitions: " .. tostring(enumeratorError))
        end
        return false
    end

    state.featureRegistry = registry
    state.hiddenFeatureIds = hiddenFeatureIds
    state.featureRegistryLoaded = true
    local count = 0
    for _ in pairs(registry) do count = count + 1 end
    logInfo("Loaded " .. tostring(count) .. " card-visible feature definitions from NpcMgr.FeatureMgr; "
        .. tostring(nonNormalCount) .. " non-Normal categories included, "
        .. tostring(hiddenInUiCount) .. " hidden, " .. tostring(excludedCount)
        .. " explicitly excluded and " .. tostring(unnamedCount) .. " labels using feature IDs.")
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
    local hasVisibleFeature = false
    for i = 1, #rawFeatures do
        local rawName = safeGet(rawFeatures[i], "Name")
        if rawName ~= nil then
            local featureId = tostring(rawName)
            featureNames[#featureNames + 1] = featureId

            local excluded = CARD_FILTER_EXCLUDED_FEATURES[featureId] == true
            local hidden = state.hiddenFeatureIds[featureId] == true
            if not excluded and not hidden then
                -- Any non-hidden feature means this recruit is not traitless,
                -- even when its definition is missing or is not a selectable
                -- normal feature. Only registry-backed IDs become checkboxes.
                hasVisibleFeature = true
                local option = state.featureRegistry[featureId]

                -- A non-hidden ID on a recruit is itself evidence of a
                -- selectable card feature. Keep it even if a mod supplied an
                -- incomplete definition file or FeatureMgr has no definition.
                if option == nil then
                    option = { id = featureId, label = featureId, unresolved = true }
                    state.featureRegistry[featureId] = option
                end

                found[featureId] = true
            end
        end
    end

    -- "No trait" means no non-hidden, non-excluded FeatureList entries.
    if not hasVisibleFeature then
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

local function copyNpcArray(source)
    local copy = {}
    for i = 1, #(source or {}) do
        copy[i] = source[i]
    end
    return copy
end

local function sameNpcSequence(left, right)
    if left == nil or right == nil or #left ~= #right then
        return false
    end
    for i = 1, #left do
        if left[i] ~= right[i] then
            local leftId = getNpcId(left[i])
            local rightId = getNpcId(right[i])
            if leftId == nil or rightId == nil or tostring(leftId) ~= tostring(rightId) then
                return false
            end
        end
    end
    return true
end

local function refreshVirtualRecruitList(wnd, targetNpcs)
    local npcList = safeGet(wnd, "_shownpclist")
    local uiList = getRecruitList(wnd)
    if npcList == nil then
        return false, "window._shownpclist became unavailable"
    end
    if uiList == nil then
        return false, "FairyGUI recruit list became unavailable"
    end

    -- _shownpclist is the data source consumed by Wnd_ZhaoLanWindow's virtual
    -- GList itemRenderer. Replace that data first, then refresh the virtual list.
    local cleared, clearError = pcall(function()
        npcList:Clear()
    end)
    if not cleared then
        return false, "_shownpclist:Clear() failed: " .. tostring(clearError)
    end

    for i = 1, #targetNpcs do
        local npc = targetNpcs[i]
        local added, addError = pcall(function()
            npcList:Add(npc)
        end)
        if not added then
            -- Roll back to the last known complete source snapshot if an Add fails.
            pcall(function() npcList:Clear() end)
            local rollback = state.sourceNpcs or {}
            for j = 1, #rollback do
                pcall(function() npcList:Add(rollback[j]) end)
            end
            pcall(function() uiList.numItems = #rollback end)
            return false, "_shownpclist:Add() failed at " .. tostring(i)
                .. ": " .. tostring(addError)
        end
    end

    local countSet, countError = pcall(function()
        uiList.numItems = #targetNpcs
    end)
    if not countSet then
        -- Keep the underlying list and virtual UI consistent if FairyGUI rejects
        -- the new logical count.
        pcall(function() npcList:Clear() end)
        local rollback = state.sourceNpcs or {}
        for i = 1, #rollback do
            pcall(function() npcList:Add(rollback[i]) end)
        end
        pcall(function() uiList.numItems = #rollback end)
        return false, "GList.numItems assignment failed: " .. tostring(countError)
    end

    -- FairyGUI's virtual GList numItems setter immediately refreshes the list,
    -- including same-count replacements. Calling RefreshVirtualList() here
    -- queues a second delayed refresh that can outlive the Hall window.
    state.list = uiList
    state.lastAppliedNpcs = copyNpcArray(targetNpcs)
    state.filteredCount = #targetNpcs
    return true, nil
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

local function syncCandidates(wnd)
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
        logSyncStatus("recruit GList.numItems is unavailable")
        return false
    end
    if state.restoreCountPending then
        -- The Hall was previously hidden while its virtual list still had the
        -- filtered logical count. Repair that count only after the Hall is
        -- shown again, never against a closing ScrollPane.
        if itemCount ~= #npcs then
            local repaired, repairError = pcall(function()
                list.numItems = #npcs
            end)
            if not repaired then
                logSyncStatus("deferred virtual-list restore failed: " .. tostring(repairError))
                return false
            end
            itemCount = tonumber(safeGet(list, "numItems"))
        end
        if itemCount == #npcs then
            state.restoreCountPending = false
        else
            logSyncStatus("deferred virtual-list restore did not reach source count")
            return false
        end
    end

    if itemCount ~= #npcs then
        logSyncStatus("GList.numItems=" .. tostring(itemCount)
            .. ", _shownpclist.Count/read=" .. tostring(#npcs))
        return false
    end

    -- This is a FairyGUI virtual list: numItems is the data count, while
    -- numChildren is only the number of currently materialized viewport cards.
    -- Keep a separate source snapshot so clearing a filter can restore all NPCs.
    if state.lastAppliedNpcs == nil or not sameNpcSequence(npcs, state.lastAppliedNpcs) then
        -- The game (or another UI filter/sort) replaced the candidate source.
        -- Force applyFilter() to write the newly filtered result even when that
        -- result happens to match the previous filtered sequence.
        state.sourceNpcs = copyNpcArray(npcs)
        state.lastAppliedNpcs = nil
    elseif state.sourceNpcs == nil then
        state.sourceNpcs = copyNpcArray(npcs)
    end

    local records = {}
    for i = 1, #(state.sourceNpcs or {}) do
        local npc = state.sourceNpcs[i]
        local traits, featureNames, featureRead = detectTraits(npc)
        records[#records + 1] = {
            npc = npc,
            npcId = getNpcId(npc),
            traits = traits,
            featureNames = featureNames,
            featureRead = featureRead
        }
    end

    state.list = list
    state.records = records
    if state.lastSyncStatus ~= nil then
        logInfo("Recruit-list sync recovered: " .. tostring(#records) .. " source recruits.")
        state.lastSyncStatus = nil
    end
    return true
end

local function recalculateAvailability()
    local previous = state.available
    local available = {}
    for i = 1, #state.records do
        local record = state.records[i]
        for featureId, _ in pairs(record.traits) do
            available[featureId] = true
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

    -- Show the complete card-visible feature catalogue, not just traits
    -- present in today's random recruit batch or traits already favorited.
    local optionMap = { [NO_TRAIT.id] = NO_TRAIT }
    for featureId, option in pairs(state.featureRegistry) do
        optionMap[featureId] = option
    end
    -- Preserve any current/selected option that was discovered dynamically.
    for featureId, _ in pairs(available) do
        local option = state.featureRegistry[featureId]
        if option ~= nil then
            optionMap[featureId] = option
        end
    end
    for featureId, selected in pairs(state.selected) do
        if selected and state.featureRegistry[featureId] ~= nil then
            optionMap[featureId] = state.featureRegistry[featureId]
        end
    end

    local function sortFeatureIds(ids)
        table.sort(ids, function(a, b)
            local left = tostring(optionMap[a].label):lower()
            local right = tostring(optionMap[b].label):lower()
            if left == right then return a < b end
            return left < right
        end)
    end

    local availableIds = {}
    local unavailableFavoriteIds = {}
    local unavailableIds = {}
    for featureId, _ in pairs(optionMap) do
        if featureId ~= NO_TRAIT.id then
            if available[featureId] then
                availableIds[#availableIds + 1] = featureId
            elseif isTraitFavorite(optionMap[featureId]) then
                -- Keep favorited but currently absent traits in the upper
                -- (available/favorites) section, after all present traits.
                unavailableFavoriteIds[#unavailableFavoriteIds + 1] = featureId
            else
                unavailableIds[#unavailableIds + 1] = featureId
            end
        end
    end
    sortFeatureIds(availableIds)
    sortFeatureIds(unavailableFavoriteIds)
    sortFeatureIds(unavailableIds)

    local visibleTraits = { NO_TRAIT }
    for i = 1, #availableIds do
        visibleTraits[#visibleTraits + 1] = optionMap[availableIds[i]]
    end
    for i = 1, #unavailableFavoriteIds do
        visibleTraits[#visibleTraits + 1] = optionMap[unavailableFavoriteIds[i]]
    end
    if #unavailableIds > 0 then
        visibleTraits[#visibleTraits + 1] = {
            id = "__unavailable_separator__",
            label = "",
            isSeparator = true
        }
    end
    for i = 1, #unavailableIds do
        visibleTraits[#visibleTraits + 1] = optionMap[unavailableIds[i]]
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
    if state.wnd == nil or state.list == nil or state.sourceNpcs == nil then
        return
    end

    local filteredNpcs = {}
    for i = 1, #state.records do
        local record = state.records[i]
        if matches(record.traits, record.featureRead) then
            filteredNpcs[#filteredNpcs + 1] = record.npc
        end
    end

    if sameNpcSequence(filteredNpcs, state.lastAppliedNpcs) then
        -- Do not rebuild the virtual list on every 0.4-second scan. A rebuild
        -- would reset its scroll position even when the filter result is unchanged.
        state.filteredCount = #filteredNpcs
        return
    end

    local ok, err = refreshVirtualRecruitList(state.wnd, filteredNpcs)
    if not ok then
        logSyncStatus(err or "could not refresh virtual recruit list")
        return
    end
    state.lastAppliedNpcs = copyNpcArray(filteredNpcs)
end

local function restoreCards()
    -- Restore the untouched candidate snapshot before the hall closes. When
    -- WindowEvent has already reported the Hall hidden, do not schedule a
    -- virtual-list refresh against a disposed FairyGUI ScrollPane.
    if state.wnd ~= nil and state.sourceNpcs ~= nil then
        if state.eventShowing and state.eventWnd == state.wnd then
            local restored = false
            pcall(function()
                local ok = refreshVirtualRecruitList(state.wnd, state.sourceNpcs)
                restored = ok == true
            end)
            state.restoreCountPending = not restored
        else
            -- Restore only the backing NPC collection after WindowEvent says
            -- the Hall is hidden. Do not touch GList.numItems here: its
            -- RefreshVirtualList path reads the ScrollPane while it is being
            -- torn down and can raise a FairyGUI null-reference.
            local npcList = safeGet(state.wnd, "_shownpclist")
            if npcList ~= nil then
                pcall(function() npcList:Clear() end)
                for i = 1, #state.sourceNpcs do
                    local npc = state.sourceNpcs[i]
                    pcall(function() npcList:Add(npc) end)
                end
            end
            state.restoreCountPending = true
        end
    end
    state.records = {}
    state.statesByCard = {}
    state.list = nil
    state.available = {}
    state.sourceNpcs = nil
    state.lastAppliedNpcs = nil
    state.filteredCount = 0
end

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
    -- GTextField defaults to AutoSizeType.Both. Disable that before setting
    -- content so SetSize creates a real layout box for alignment and clipping.
    safeSet(text, "autoSize", CS.FairyGUI.AutoSizeType.None)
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

local function stopUiEventPropagation(context)
    if context == nil then return end
    local ok, err = pcall(function()
        context:StopPropagation()
    end)
    if not ok and not state.stopPropagationWarningLogged then
        state.stopPropagationWarningLogged = true
        logWarning("Could not stop FairyGUI click propagation: " .. tostring(err))
    end
end

local function getPanelPointerY(context)
    local panel = state.panel
    if panel == nil or context == nil then return nil end

    local inputEvent = safeGet(context, "inputEvent")
    local globalX = tonumber(safeGet(inputEvent, "x"))
    local globalY = tonumber(safeGet(inputEvent, "y"))
    if globalX == nil or globalY == nil then
        local position = safeGet(inputEvent, "position")
        globalX = tonumber(safeGet(position, "x"))
        globalY = tonumber(safeGet(position, "y"))
    end
    if globalX == nil or globalY == nil then return nil end

    local ok, localPosition = pcall(function()
        return panel:GlobalToLocal(CS.UnityEngine.Vector2(globalX, globalY))
    end)
    if not ok or localPosition == nil then return nil end
    return tonumber(safeGet(localPosition, "y"))
end

local function getRootPointerPosition(context)
    if context == nil then return nil, nil end
    local inputEvent = safeGet(context, "inputEvent")
    local globalX = tonumber(safeGet(inputEvent, "x"))
    local globalY = tonumber(safeGet(inputEvent, "y"))
    if globalX == nil or globalY == nil then
        local position = safeGet(inputEvent, "position")
        globalX = tonumber(safeGet(position, "x"))
        globalY = tonumber(safeGet(position, "y"))
    end
    if globalX == nil or globalY == nil then return nil, nil end

    local root = state.root
    if root ~= nil then
        local ok, localPosition = pcall(function()
            return root:GlobalToLocal(CS.UnityEngine.Vector2(globalX, globalY))
        end)
        if ok and localPosition ~= nil then
            local x = tonumber(safeGet(localPosition, "x"))
            local y = tonumber(safeGet(localPosition, "y"))
            if x ~= nil and y ~= nil then return x, y end
        end
    end

    -- The root is normally unscaled; keeping the raw pointer coordinates as a
    -- fallback still permits movement if this FairyGUI build lacks conversion.
    return globalX, globalY
end

local function addClickTarget(parent, x, y, w, h, onClick)
    -- GTextField.onClick does not reliably receive pointer input in this
    -- FairyGUI setup. Use a transparent GGraph hit target, like the working
    -- AND/OR controls, layered above the text. Stop bubbling so the same click
    -- cannot activate parent Hall/window handlers after this control handles it.
    local graph = CS.FairyGUI.GGraph()
    local transparentLine = CS.UnityEngine.Color(0, 0, 0, 0)
    local transparentFill = CS.UnityEngine.Color(0, 0, 0, 0.01)
    graph:DrawRect(w, h, 0, transparentLine, transparentFill)
    graph:SetXY(x, y)
    graph.touchable = true
    graph.onClick:Add(function(context)
        stopUiEventPropagation(context)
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
    local visible = state.filteredCount or 0
    local selected = {}
    for traitId, enabled in pairs(state.selected) do
        if enabled then selected[#selected + 1] = traitId end
    end
    table.sort(selected)
    logInfo("Trait filter applied: mode=" .. tostring(state.mode)
        .. " selected=" .. table.concat(selected, ",")
        .. " visible=" .. tostring(visible) .. "/" .. tostring(#state.records))
end

local function centerButtonLabel(label, x, y, w, h)
    -- With AutoSizeType.None the text field keeps the full button rectangle,
    -- so FairyGUI can center the glyphs inside that fixed-width box.
    label:SetXY(x, y)
    label:SetSize(w, h)
    safeSet(label, "align", CS.FairyGUI.AlignType.Center)
    label.touchable = false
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
        stopUiEventPropagation(context)
        onClick()
    end)
    local label = addText(parent, text, x, y, w, h, 12,
        CS.UnityEngine.Color(0.92, 0.88, 0.78, 1), nil)
    centerButtonLabel(label, x, y, w, h)
    return graph
end

local function destroyPanel()
    removeFromRoot(state.panel)
    state.panel = nil
    state.panelBody = nil
    state.panelExpandedHeight = 0
    state.traitViewport = nil
    state.traitScrollLabel = nil
    state.traitScrollTrack = nil
    state.traitScrollThumb = nil
    state.traitScrollDragging = false
    state.traitScrollDragOffset = 0
    state.rowControls = {}
end

local function updateTraitRowVisual(traitId)
    local id = tostring(traitId)
    local controls = state.rowControls[id]
    if controls == nil then
        return false
    end

    local selected = state.selected[id] == true
    local favorite = isTraitFavorite({ id = id, label = controls.label })
    local starText = favorite and "★" or "☆"
    local starColor = favorite and CS.UnityEngine.Color(0.98, 0.78, 0.25, 1)
        or CS.UnityEngine.Color(0.58, 0.55, 0.49, 1)

    local labelOk = safeSet(controls.checkLabel, "text", controls.label)
    local markOk = safeSet(controls.checkboxMark, "visible", selected)
    if controls.checkboxButton ~= nil then
        safeSet(controls.checkboxButton, "selected", selected)
    end
    local starTextOk = safeSet(controls.starLabel, "text", starText)
    local starColorOk = safeSet(controls.starLabel, "color", starColor)
    return labelOk and markOk and starTextOk and starColorOk
end

local function refreshTraitRowVisuals()
    for traitId, _ in pairs(state.rowControls) do
        updateTraitRowVisual(traitId)
    end
end

local function makeTraitSelectionHandler(traitId)
    -- Bind the row ID in this handler's own scope. Update the existing label
    -- directly; do not destroy/rebuild the panel while FairyGUI dispatches click.
    local id = tostring(traitId)
    return function()
        logFirstControlClick("checkbox", id)
        local selected = not (state.selected[id] == true)
        state.selected[id] = selected and true or nil
        local visualUpdated = updateTraitRowVisual(id)
        logInfo("Trait checkbox toggled: id=" .. id .. " selected=" .. tostring(selected)
            .. " visualUpdated=" .. tostring(visualUpdated))
        applyFilter()
        logFilterResult()
    end
end

local function makeTraitFavoriteHandler(traitId, traitLabel)
    local id = tostring(traitId)
    local label = tostring(traitLabel or id)
    return function()
        logFirstControlClick("favorite", id)
        local favorite, saved = setTraitFavorite({ id = id, label = label })
        local visualUpdated = updateTraitRowVisual(id)
        logInfo("Trait favorite toggled: id=" .. id .. " favorite=" .. tostring(favorite)
            .. " saved=" .. tostring(saved) .. " visualUpdated=" .. tostring(visualUpdated))
        applyFilter()
    end
end

local function updateTraitScrollbar()
    local track = state.traitScrollTrack
    local thumb = state.traitScrollThumb
    if track == nil or thumb == nil then return end

    local total = #(state.visibleTraits or {})
    local visibleRows = math.max(1, tonumber(state.traitVisibleRows) or 1)
    local trackHeight = math.max(1, tonumber(state.traitScrollTrackHeight) or 1)
    local maxFirst = math.max(0, total - visibleRows)
    if maxFirst == 0 then
        thumb:SetSize(6, trackHeight)
        thumb:SetXY(266, 84)
        thumb.visible = false
        track.visible = false
        return
    end

    local thumbHeight = math.max(22, math.floor(trackHeight * visibleRows / total))
    thumbHeight = math.min(trackHeight, thumbHeight)
    local thumbTravel = math.max(0, trackHeight - thumbHeight)
    local thumbY = maxFirst > 0
        and math.floor(thumbTravel * (state.traitScrollIndex or 0) / maxFirst) or 0
    thumb:SetSize(6, thumbHeight)
    thumb:SetXY(266, 84 + thumbY)
    thumb.visible = true
    track.visible = true
end

local function renderTraitRows()
    local viewport = state.traitViewport
    if viewport == nil then
        return
    end

    pcall(function()
        viewport:RemoveChildren()
    end)
    state.rowControls = {}

    local traits = state.visibleTraits or {}
    local visibleRows = math.max(1, tonumber(state.traitVisibleRows) or 1)
    local maxFirst = math.max(0, #traits - visibleRows)
    state.traitScrollIndex = math.max(0, math.min(maxFirst, state.traitScrollIndex or 0))
    local firstIndex = state.traitScrollIndex + 1
    local lastIndex = math.min(#traits, firstIndex + visibleRows - 1)

    for i = firstIndex, lastIndex do
        local trait = traits[i]
        local rowY = (i - firstIndex) * 25

        if trait.isSeparator then
            -- Dashed separator between present traits/favorites and absent traits.
            for dashX = 4, 240, 8 do
                local dash = CS.FairyGUI.GGraph()
                dash:DrawRect(4, 1, 0,
                    CS.UnityEngine.Color(0.52, 0.47, 0.39, 0.85),
                    CS.UnityEngine.Color(0.52, 0.47, 0.39, 0.85))
                dash:SetXY(dashX, rowY + 12)
                dash.touchable = false
                viewport:AddChild(dash)
            end
        else
            local traitId = tostring(trait.id)
            local traitLabel = tostring(trait.label or traitId)
            local selected = state.selected[traitId] == true
            local favorite = isTraitFavorite(trait)
            local available = state.available[traitId] == true
            local labelColor
            if available or traitId == NO_TRAIT.id then
                labelColor = CS.UnityEngine.Color(0.91, 0.88, 0.81, 1)
            else
                labelColor = CS.UnityEngine.Color(0.43, 0.41, 0.38, 1)
            end

            local selectHandler = makeTraitSelectionHandler(traitId)
            local checkboxButton = nil
            local nativeButtonOk = pcall(function()
                checkboxButton = CS.FairyGUI.GButton()
                checkboxButton.mode = CS.FairyGUI.ButtonMode.Check
                checkboxButton.changeStateOnClick = true
                checkboxButton.selected = selected
                checkboxButton:SetSize(18, 18)
                checkboxButton:SetXY(0, rowY + 2)
                checkboxButton.touchable = true
                viewport:AddChild(checkboxButton)
                checkboxButton.onClick:Add(function(context)
                    stopUiEventPropagation(context)
                    selectHandler()
                end)
            end)
            if not nativeButtonOk then
                if checkboxButton ~= nil then
                    pcall(function() checkboxButton.touchable = false end)
                end
                checkboxButton = nil
                addClickTarget(viewport, 0, rowY, 20, 23, selectHandler)
            end

            -- Draw an actual square checkbox indicator rather than textual [x]/[ ].
            -- The native FairyGUI check-mode button handles the checkbox input/state;
            -- these simple graphs provide a visible skin without an external package.
            local checkboxFrame = CS.FairyGUI.GGraph()
            checkboxFrame:DrawRect(14, 14, 1,
                CS.UnityEngine.Color(0.70, 0.62, 0.48, 1),
                CS.UnityEngine.Color(0.055, 0.05, 0.045, 1))
            checkboxFrame:SetXY(2, rowY + 4)
            checkboxFrame.touchable = false
            viewport:AddChild(checkboxFrame)

            local checkboxMark = CS.FairyGUI.GGraph()
            checkboxMark:DrawRect(8, 8, 0,
                CS.UnityEngine.Color(0.87, 0.72, 0.40, 1),
                CS.UnityEngine.Color(0.87, 0.72, 0.40, 1))
            checkboxMark:SetXY(5, rowY + 7)
            checkboxMark.visible = selected
            checkboxMark.touchable = false
            viewport:AddChild(checkboxMark)

            local checkLabel = addText(viewport, traitLabel,
                22, rowY, 194, 23, 12, labelColor, nil)

            local starColor = favorite and CS.UnityEngine.Color(0.98, 0.78, 0.25, 1)
                or CS.UnityEngine.Color(0.58, 0.55, 0.49, 1)
            local starLabel = addText(viewport, favorite and "★" or "☆",
                222, rowY, 24, 23, 15, starColor, nil)

            state.rowControls[traitId] = {
                checkLabel = checkLabel,
                checkboxButton = checkboxButton,
                checkboxMark = checkboxMark,
                starLabel = starLabel,
                label = traitLabel
            }

            addClickTarget(viewport, 20, rowY, 198, 23, selectHandler)
            addClickTarget(viewport, 220, rowY, 28, 23,
                makeTraitFavoriteHandler(traitId, traitLabel))
        end
    end

    if state.traitScrollLabel ~= nil then
        if #traits == 0 then
            state.traitScrollLabel.text = "No traits"
        else
            state.traitScrollLabel.text = "Showing " .. tostring(firstIndex) .. "-"
                .. tostring(lastIndex) .. " of " .. tostring(#traits) .. " · drag bar or wheel"
        end
    end
    updateTraitScrollbar()
end
local function scrollTraitRows(deltaRows)
    local traits = state.visibleTraits or {}
    local visibleRows = math.max(1, tonumber(state.traitVisibleRows) or 1)
    local maxFirst = math.max(0, #traits - visibleRows)
    state.traitScrollIndex = math.max(0, math.min(maxFirst,
        (state.traitScrollIndex or 0) + deltaRows))
    renderTraitRows()
end

local function scrollTraitRowsToPercentage(percentage)
    local traits = state.visibleTraits or {}
    local visibleRows = math.max(1, tonumber(state.traitVisibleRows) or 1)
    local maxFirst = math.max(0, #traits - visibleRows)
    local value = math.max(0, math.min(1, tonumber(percentage) or 0))
    state.traitScrollIndex = math.floor(maxFirst * value + 0.5)
    renderTraitRows()
end

local function refreshPanel()
    if state.root == nil then
        return
    end

    if state.panel ~= nil then
        state.panelX = tonumber(safeGet(state.panel, "x")) or state.panelX
        state.panelY = tonumber(safeGet(state.panel, "y")) or state.panelY
    end
    removeFromRoot(state.panel)
    state.panel = nil
    state.panelBody = nil
    state.panelExpandedHeight = 0
    state.traitViewport = nil
    state.traitScrollLabel = nil
    state.rowControls = {}
    state.traitScrollTrack = nil
    state.traitScrollThumb = nil
    state.traitScrollTrackHeight = 0
    state.traitScrollDragging = false
    state.traitScrollDragOffset = 0

    local panelWidth = 278
    local headerHeight = 32
    local rootWidth = tonumber(safeGet(state.root, "width")) or 1280
    local rootHeight = tonumber(safeGet(state.root, "height")) or 720

    -- Fit the list to the current catalogue, with a 12-row maximum.
    local totalTraitRows = math.max(1, #(state.visibleTraits or {}))
    local maxRowsForScreen = math.max(1, math.floor((rootHeight - 160) / 25))
    local visibleRows = math.min(totalTraitRows, 12, maxRowsForScreen)
    local viewportHeight = visibleRows * 25
    local expandedHeight = 126 + viewportHeight
    -- Use one anchor for both expanded and collapsed states. The initial
    -- location is centered vertically; after the player drags the header,
    -- keep that position whenever the panel is rebuilt.
    local defaultY = math.max(12, math.floor((rootHeight - expandedHeight) / 2))
    local defaultX = math.max(12, rootWidth - panelWidth - 22)
    local x = tonumber(state.panelX) or defaultX
    local panelY = tonumber(state.panelY) or defaultY
    local maxX = math.max(12, rootWidth - panelWidth - 12)
    local maxY = math.max(12, rootHeight - expandedHeight - 12)
    x = math.max(12, math.min(maxX, x))
    panelY = math.max(12, math.min(maxY, panelY))
    state.panelX = x
    state.panelY = panelY

    local expanded = state.panelOpen == true
    local panelHeight = expanded and expandedHeight or headerHeight

    local panel = CS.FairyGUI.GComponent()
    panel.name = "SpiritMasterTraitFilter.Panel"
    panel:SetSize(panelWidth, panelHeight)
    panel:SetXY(x, panelY)
    panel.opaque = true
    state.root:AddChild(panel)
    state.panel = panel
    state.panelExpandedHeight = expandedHeight

    -- The body remains constructed while collapsed, but is hidden. That lets
    -- the header expand/collapse without destroying controls during a click.
    local body = CS.FairyGUI.GComponent()
    body.name = "SpiritMasterTraitFilter.PanelBody"
    body:SetSize(panelWidth, expandedHeight)
    body:SetXY(0, 0)
    body.visible = expanded
    panel:AddChild(body)
    state.panelBody = body

    local background = CS.FairyGUI.GGraph()
    background:DrawRect(panelWidth, expandedHeight, 1,
        CS.UnityEngine.Color(0.62, 0.49, 0.30, 1),
        CS.UnityEngine.Color(0.075, 0.065, 0.055, 0.97))
    body:AddChild(background)

    addText(body, "Match selected traits:", 13, 35, 122, 22, 12,
        CS.UnityEngine.Color(0.82, 0.79, 0.72, 1), nil)

    addButton(body, "ALL", 146, 34, 52, 23, function()
        state.mode = "AND"
        applyFilter()
        refreshPanel()
    end, state.mode == "AND")
    addButton(body, "ANY", 204, 34, 52, 23, function()
        state.mode = "OR"
        applyFilter()
        refreshPanel()
    end, state.mode == "OR")

    local scrollLabel = addText(body, "", 13, 61, 252, 18, 9,
        CS.UnityEngine.Color(0.66, 0.63, 0.57, 1), nil)
    state.traitScrollLabel = scrollLabel

    local viewport = CS.FairyGUI.GComponent()
    viewport.name = "SpiritMasterTraitFilter.TraitViewport"
    viewport:SetSize(252, viewportHeight)
    viewport:SetXY(12, 84)
    viewport.opaque = true
    viewport.touchable = true
    pcall(function()
        xlua.private_accessible(CS.FairyGUI.GComponent)
        viewport:SetupOverflow(CS.FairyGUI.OverflowType.Hidden)
    end)
    body:AddChild(viewport)
    state.traitViewport = viewport
    state.traitVisibleRows = visibleRows

    local scrollTrack = CS.FairyGUI.GGraph()
    scrollTrack:DrawRect(6, viewportHeight, 0,
        CS.UnityEngine.Color(0.28, 0.25, 0.21, 1),
        CS.UnityEngine.Color(0.18, 0.16, 0.13, 0.95))
    scrollTrack:SetXY(266, 84)
    scrollTrack.touchable = true
    body:AddChild(scrollTrack)
    state.traitScrollTrack = scrollTrack
    state.traitScrollTrackHeight = viewportHeight

    local scrollThumb = CS.FairyGUI.GGraph()
    scrollThumb:DrawRect(6, 22, 0,
        CS.UnityEngine.Color(0.78, 0.65, 0.43, 1),
        CS.UnityEngine.Color(0.62, 0.48, 0.29, 1))
    scrollThumb:SetXY(266, 84)
    scrollThumb.touchable = true
    body:AddChild(scrollThumb)
    state.traitScrollThumb = scrollThumb

    local function moveScrollbarThumb(context)
        local panelY = getPanelPointerY(context)
        if panelY == nil then return end

        local thumb = state.traitScrollThumb
        if thumb == nil then return end
        local trackHeight = math.max(1, tonumber(state.traitScrollTrackHeight) or 1)
        local thumbHeight = tonumber(safeGet(thumb, "height")) or 22
        local thumbTravel = math.max(0, trackHeight - thumbHeight)
        if thumbTravel <= 0 then return end

        local desiredThumbTop = panelY - 84 - (state.traitScrollDragOffset or 0)
        scrollTraitRowsToPercentage(desiredThumbTop / thumbTravel)
    end

    scrollThumb.onTouchBegin:Add(function(context)
        stopUiEventPropagation(context)
        local panelY = getPanelPointerY(context)
        local thumbTop = tonumber(safeGet(scrollThumb, "y")) or 84
        state.traitScrollDragOffset = panelY ~= nil and (panelY - thumbTop) or 0
        state.traitScrollDragging = true
        local captured, captureError = pcall(function()
            context:CaptureTouch()
        end)
        if not captured and not state.traitScrollCaptureWarningLogged then
            state.traitScrollCaptureWarningLogged = true
            logWarning("Could not capture scrollbar thumb touch: " .. tostring(captureError))
        end
    end)

    scrollThumb.onTouchMove:Add(function(context)
        if not state.traitScrollDragging then return end
        stopUiEventPropagation(context)
        moveScrollbarThumb(context)
    end)

    scrollThumb.onTouchEnd:Add(function(context)
        stopUiEventPropagation(context)
        state.traitScrollDragging = false
        state.traitScrollDragOffset = 0
    end)

    scrollTrack.onClick:Add(function(context)
        stopUiEventPropagation(context)
        local traits = state.visibleTraits or {}
        local visibleRowsNow = math.max(1, tonumber(state.traitVisibleRows) or 1)
        local maxFirst = math.max(0, #traits - visibleRowsNow)
        if maxFirst > 0 then
            local panelYNow = getPanelPointerY(context)
            if panelYNow ~= nil then
                scrollTraitRowsToPercentage((panelYNow - 84) / math.max(1, viewportHeight))
            end
        end
    end)

    local rootContainer = safeGet(viewport, "rootContainer")
    local wheelListener = safeGet(rootContainer, "onMouseWheel")
    if wheelListener ~= nil then
        local wheelOk = pcall(function()
            wheelListener:Add(function(context)
                local inputEvent = safeGet(context, "inputEvent")
                local wheelDelta = tonumber(safeGet(inputEvent, "mouseWheelDelta")) or 0
                if wheelDelta ~= 0 then
                    scrollTraitRows(wheelDelta > 0 and 3 or -3)
                    pcall(function() context:PreventDefault() end)
                end
            end)
        end)
        if not wheelOk then
            logWarning("Could not attach the trait-list mouse-wheel handler.")
        end
    else
        logWarning("Trait-list viewport has no mouse-wheel event listener; use the scrollbar.")
    end

    renderTraitRows()

    local availableCount = 0
    for featureId, isAvailable in pairs(state.available) do
        if isAvailable and featureId ~= NO_TRAIT.id then
            availableCount = availableCount + 1
        end
    end
    local footerY = expandedHeight - 34
    addText(body, "Live features: " .. tostring(availableCount),
        14, footerY, 155, 25, 10, CS.UnityEngine.Color(0.68, 0.65, 0.59, 1), nil)
    addButton(body, "Clear", 207, footerY, 58, 25, function()
        state.selected = {}
        state.traitScrollIndex = 0
        refreshTraitRowVisuals()
        applyFilter()
    end, false)

    -- One header is the only persistent UI surface. Clicking it toggles the
    -- embedded filter body and saves the choice for the next Hall visit.
    local header = CS.FairyGUI.GGraph()
    header:DrawRect(panelWidth, headerHeight, 1,
        CS.UnityEngine.Color(0.67, 0.53, 0.34, 1),
        CS.UnityEngine.Color(0.12, 0.10, 0.08, 0.98))
    header:SetXY(0, 0)
    header.touchable = true
    panel:AddChild(header)

    -- The header doubles as a drag handle. Capture the touch so movement
    -- continues even after the pointer leaves the 32px header rectangle.
    header.onTouchBegin:Add(function(context)
        stopUiEventPropagation(context)
        local pointerX, pointerY = getRootPointerPosition(context)
        if pointerX == nil or pointerY == nil then return end
        state.panelDragging = true
        state.panelDragMoved = false
        state.panelDragPointerX = pointerX
        state.panelDragPointerY = pointerY
        state.panelDragOriginX = tonumber(safeGet(panel, "x")) or x
        state.panelDragOriginY = tonumber(safeGet(panel, "y")) or panelY
        local captured, captureError = pcall(function()
            context:CaptureTouch()
        end)
        if not captured and not state.panelDragCaptureWarningLogged then
            state.panelDragCaptureWarningLogged = true
            logWarning("Could not capture filter-panel header touch: " .. tostring(captureError))
        end
    end)

    header.onTouchMove:Add(function(context)
        if not state.panelDragging then return end
        stopUiEventPropagation(context)
        local pointerX, pointerY = getRootPointerPosition(context)
        if pointerX == nil or pointerY == nil then return end

        local deltaX = pointerX - (state.panelDragPointerX or pointerX)
        local deltaY = pointerY - (state.panelDragPointerY or pointerY)
        if math.abs(deltaX) > 2 or math.abs(deltaY) > 2 then
            state.panelDragMoved = true
        end

        local nextX = (state.panelDragOriginX or x) + deltaX
        local nextY = (state.panelDragOriginY or panelY) + deltaY
        local rootWidthNow = tonumber(safeGet(state.root, "width")) or rootWidth
        local rootHeightNow = tonumber(safeGet(state.root, "height")) or rootHeight
        local maxXNow = math.max(12, rootWidthNow - panelWidth - 12)
        -- Keep the expanded body on-screen even when the panel is collapsed.
        local maxYNow = math.max(12, rootHeightNow - expandedHeight - 12)
        nextX = math.max(12, math.min(maxXNow, nextX))
        nextY = math.max(12, math.min(maxYNow, nextY))

        panel:SetXY(nextX, nextY)
        state.panelX = nextX
        state.panelY = nextY
    end)

    header.onTouchEnd:Add(function(context)
        stopUiEventPropagation(context)
        state.panelDragging = false
        state.panelDragPointerX = nil
        state.panelDragPointerY = nil
        state.panelDragOriginX = nil
        state.panelDragOriginY = nil
    end)

    header.onClick:Add(function(context)
        stopUiEventPropagation(context)
        -- FairyGUI may dispatch Click after TouchEnd. Do not treat a completed
        -- drag as a click that collapses the panel.
        if state.panelDragMoved then
            state.panelDragMoved = false
            return
        end
        state.panelOpen = not state.panelOpen
        savePanelState()
        body.visible = state.panelOpen
        panel:SetSize(panelWidth, state.panelOpen and expandedHeight or headerHeight)
        -- Deliberately do not move the panel: the header stays at the same
        -- screen position in both states.
    end)

    addText(panel, "Traits filter", 12, 0, panelWidth - 24, headerHeight,
        14, CS.UnityEngine.Color(0.96, 0.87, 0.66, 1), nil)
end

local function removeFilterButton()
    -- Kept as the Hall-cleanup entry point; the old separate trigger is gone.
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
