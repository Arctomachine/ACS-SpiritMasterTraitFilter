-- Spirit Master Hall candidate discovery, virtual-list synchronization, and filtering.
-- Module initializer receives the shared application context from Scripts/main.lua.
return function(app)
local state = app.state
local NO_TRAIT = app.NO_TRAIT
local safeGet = app.safeGet
local logInfo = app.logInfo
local logWarning = app.logWarning
local detectTraits = app.detectTraits
local isTraitFavorite = app.isTraitFavorite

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


    app.getCurrentWindow = getCurrentWindow
    app.syncCandidates = syncCandidates
    app.recalculateAvailability = recalculateAvailability
    app.applyFilter = applyFilter
    app.restoreCards = restoreCards
end
