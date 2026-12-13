-- FairyGUI panel construction, row rendering, scrolling, and input handlers.
-- Module initializer receives the shared application context from Scripts/main.lua.
return function(app)
local state = app.state
local NO_TRAIT = app.NO_TRAIT
local safeGet = app.safeGet
local safeSet = app.safeSet
local logInfo = app.logInfo
local logWarning = app.logWarning
local isTraitFavorite = app.isTraitFavorite
local setTraitFavorite = app.setTraitFavorite
local savePanelState = app.savePanelState
local applyFilter = app.applyFilter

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


    app.refreshPanel = refreshPanel
    app.removeFilterButton = removeFilterButton
end
