-- Feature catalogue discovery and NPC trait extraction.
-- Module initializer receives the shared application context from Scripts/main.lua.
return function(app)
local state = app.state
local NO_TRAIT = app.NO_TRAIT
local CARD_FILTER_EXCLUDED_FEATURES = app.CARD_FILTER_EXCLUDED_FEATURES
local safeGet = app.safeGet
local isTrueValue = app.isTrueValue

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


    app.loadFeatureRegistry = loadFeatureRegistry
    app.detectTraits = detectTraits
end
