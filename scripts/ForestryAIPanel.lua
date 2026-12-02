-- FS25_ForestryAI panel: FS25-style HUD card and pop-up window (tabs Control / Settings).
-- Open / close the window with the FAI_PANEL key (default Alt+J). Colors come from the game's own GUI presets.

ForestryAIPanel = {}
local P = ForestryAIPanel

P.state = 0        -- 0 hidden, 1 window open (mouse cursor on)
P.tab = 1          -- 1 control, 2 settings
P.cursorOn = false
P.ctxOn = false
P.left = 0.62
P.top = 0.86
P.dragging = false
P.dragDX = 0
P.dragDY = 0
P.mouseX = 0
P.mouseY = 0

P.ui = {hud = 1, pos = 1, scale = 2, opacity = 2, labels = true}
P.SCALES = {0.85, 1.0, 1.2}
P.OPACITIES = {0.7, 0.85, 1.0}
P.FEES = {0, 25, 50, 100, 250, 500, 1000}

-- FS25 GUI presets (dataS/guiProfiles.xml)
local C = {
    mainDark = {0.00439, 0.00478, 0.00368},
    mainGrey = {0.01681, 0.01764, 0.016},
    greenDark = {0.00913, 0.01033, 0.00651},
    highlight = {0.22323, 0.40724, 0.00368},
    green = {0.33716, 0.55834, 0.0003},
    light = {0.89627, 0.92158, 0.81485},
    lightBeige = {0.76815, 0.76052, 0.70838},
    beige = {0.61721, 0.59062, 0.55201},
    darkBeige = {0.47932, 0.4452, 0.39676},
    orangeDark = {0.53328, 0.06301, 0.00335},
    listItem = {0.02732, 0.02732, 0.02732},
    grey = {0.04231, 0.04231, 0.04231},
    greyLight = {0.20156, 0.20156, 0.20156},
    white = {1, 1, 1}
}

local function T(key, fallback)
    if g_i18n ~= nil and g_i18n:hasText(key) then
        return g_i18n:getText(key)
    end
    return fallback
end
P.T = T

local function S()
    return P.SCALES[P.ui.scale] or 1
end

local function px(v)
    return v * S() / g_screenWidth
end

local function py(v)
    return v * S() / g_screenHeight
end

local function alpha()
    return P.OPACITIES[P.ui.opacity] or 0.85
end

local function rect(x, y, w, h, c, a)
    drawFilledRect(x, y, w, h, c[1], c[2], c[3], a or 1)
end

local function text(x, y, size, str, c, align, bold, a)
    setTextBold(bold == true)
    setTextAlignment(align or RenderText.ALIGN_LEFT)
    setTextVerticalAlignment(RenderText.VERTICAL_ALIGN_MIDDLE)
    setTextColor(c[1], c[2], c[3], a or 1)
    renderText(x, y, size, str)
    setTextVerticalAlignment(RenderText.VERTICAL_ALIGN_BASELINE)
    setTextAlignment(RenderText.ALIGN_LEFT)
    setTextBold(false)
end

local function clip(str, size, maxW, bold)
    setTextBold(bold == true)
    while #str > 1 and getTextWidth(size, str) > maxW do
        str = string.sub(str, 1, #str - 1)
    end
    setTextBold(false)
    return str
end

-- ---------------------------------------------------------------- persistence

function P.settingsPath()
    return getUserProfileAppPath() .. "modSettings/FS25_ForestryAI.xml"
end

function P.saveUi()
    pcall(function()
        createFolder(getUserProfileAppPath() .. "modSettings/")
        local file = createXMLFile("faiUi", P.settingsPath(), "forestryAI")
        setXMLInt(file, "forestryAI.ui#hud", P.ui.hud)
        setXMLInt(file, "forestryAI.ui#pos", P.ui.pos)
        setXMLInt(file, "forestryAI.ui#scale", P.ui.scale)
        setXMLInt(file, "forestryAI.ui#opacity", P.ui.opacity)
        setXMLBool(file, "forestryAI.ui#labels", P.ui.labels)
        saveXMLFile(file)
        delete(file)
    end)
end

function P.loadUi()
    pcall(function()
        local path = P.settingsPath()
        if fileExists(path) then
            local file = loadXMLFile("faiUi", path)
            P.ui.hud = Utils.clamp(getXMLInt(file, "forestryAI.ui#hud") or 1, 1, 3)
            P.ui.pos = Utils.clamp(getXMLInt(file, "forestryAI.ui#pos") or 1, 1, 4)
            P.ui.scale = Utils.clamp(getXMLInt(file, "forestryAI.ui#scale") or 2, 1, 3)
            P.ui.opacity = Utils.clamp(getXMLInt(file, "forestryAI.ui#opacity") or 2, 1, 3)
            local labels = getXMLBool(file, "forestryAI.ui#labels")
            P.ui.labels = labels == nil and true or labels
            delete(file)
        end
    end)
end

function P:loadMap()
    P.loadUi()
end

-- ---------------------------------------------------------------- commands

function P.sendFlip()
    ForestryAI.sendCommand(ForestryAI.CMD_FLIP, 0, 0, 0, 0, 0, 0)
end

function P.sendClear()
    ForestryAI.sendCommand(ForestryAI.CMD_CLEAR, 0, 0, 0, 0, 0, 0)
end

function P.getActions()
    return {
        {label = function() return ForestryAI.running and T("fai_stop", "STOP CREW") or T("fai_start", "START CREW") end,
         click = ForestryAI.actionToggle, wide = true, primary = true},
        {label = function() return T("fai_mark", "Mark tree (aimed)") end, click = ForestryAI.actionMark},
        {label = function() return T("fai_pile", "Set pile (aimed)") end, click = ForestryAI.actionPile},
        {label = function() return T("fai_unpile", "Remove pile") end, click = ForestryAI.actionUnpile},
        {label = function() return T("fai_flip", "Flip felling side") end, click = P.sendFlip},
        {label = function() return T("fai_area", "Mark area") end, click = function() ForestryAI.actionArea(false) end},
        {label = function() return T("fai_unarea", "Unmark area") end, click = function() ForestryAI.actionArea(true) end},
        {label = function() return T("fai_farmland", "Mark farmland") end, click = ForestryAI.actionFarmland},
        {label = function() return T("fai_clear", "Unmark all trees") end, click = P.sendClear},
        {label = function() return T("fai_stumps", "Mark stumps") end, click = ForestryAI.actionStumpArea},
        {label = function() return T("fai_unstump", "Remove stumps") end, click = ForestryAI.actionStump}
    }
end

local function cycleList(list, current, dir)
    local index = 1
    for i, v in ipairs(list) do
        if math.abs(v - current) < 0.001 then
            index = i
        end
    end
    index = index + dir
    if index > #list then
        index = 1
    elseif index < 1 then
        index = #list
    end
    return list[index]
end

local function cycleUi(key, max, dir)
    local v = P.ui[key] + dir
    if v > max then
        v = 1
    elseif v < 1 then
        v = max
    end
    P.ui[key] = v
    P.saveUi()
end

function P.getSettingRows()
    local s = ForestryAI.settings
    local onOff = function(v) return v and T("fai_on", "On") or T("fai_off", "Off") end
    return {
        {group = T("fai_group_crew", "Crew settings")},
        {label = T("fai_set_length", "Log length"), value = function() return string.format("%.0f m", ForestryAI.logLength) end,
         change = function(dir) ForestryAI.actionLength(cycleList(ForestryAI.LENGTHS, ForestryAI.logLength, dir)) end},
        {label = T("fai_set_radius", "Area radius"), value = function() return string.format("%.0f m", s.radius) end,
         change = function(dir) ForestryAI.actionSetting(1, dir) end},
        {label = T("fai_set_thickness", "Min trunk thickness"),
         value = function() return s.minDiameter > 0 and string.format("%.0f cm", s.minDiameter * 100) or T("fai_off", "Off") end,
         change = function(dir) ForestryAI.actionSetting(2, dir) end},
        {label = T("fai_set_species", "Species"), value = function() return s.species ~= "" and s.species or T("fai_all", "All") end,
         change = function(dir) ForestryAI.actionSetting(3, dir) end},
        {label = T("fai_set_crew", "Crew size"), value = function() return tostring(s.crew) end,
         change = function(dir) ForestryAI.actionSetting(4, dir) end},
        {label = T("fai_set_speed", "Animation speed"), value = function() return string.format("x%.1f", s.speed) end,
         change = function(dir) ForestryAI.actionSetting(5, dir) end},
        {label = T("fai_set_fee", "Fee per felled tree"), value = function() return string.format("%.0f", s.fee) end,
         change = function(dir) ForestryAI.actionSetting(6, cycleList(P.FEES, s.fee, dir)) end},
        {group = T("fai_group_ui", "Interface")},
        {label = T("fai_set_hud", "HUD display"),
         value = function() return ({T("fai_auto", "Auto (when active)"), T("fai_always", "Always"), T("fai_off", "Off")})[P.ui.hud] end,
         change = function(dir) cycleUi("hud", 3, dir) end},
        {label = T("fai_set_pos", "HUD position"),
         value = function() return ({T("fai_pos1", "Top left"), T("fai_pos2", "Top right"), T("fai_pos3", "Bottom left"), T("fai_pos4", "Bottom right")})[P.ui.pos] end,
         change = function(dir) cycleUi("pos", 4, dir) end},
        {label = T("fai_set_scale", "Interface size"), value = function() return string.format("%.0f %%", S() * 100) end,
         change = function(dir) cycleUi("scale", 3, dir) end},
        {label = T("fai_set_opacity", "Window opacity"), value = function() return string.format("%.0f %%", alpha() * 100) end,
         change = function(dir) cycleUi("opacity", 3, dir) end},
        {label = T("fai_set_labels", "Labels in the world"), value = function() return onOff(P.ui.labels) end,
         change = function(dir) P.ui.labels = not P.ui.labels; P.saveUi() end}
    }
end

-- ---------------------------------------------------------------- window layout

P.WIDTH = 360
P.TITLE_H = 36
P.TAB_H = 30
P.PAD = 12
P.ROW_H = 30
P.GROUP_H = 28
P.STATUS_H = 30

-- returns the clickable regions and the window height (design pixels)
function P.layout()
    local hits = {}
    local x0, top = P.left, P.top
    local w = px(P.WIDTH)
    local y = P.TITLE_H

    table.insert(hits, {x = x0 + w - px(30), y = top - py(P.TITLE_H - 6), w = px(24), h = py(24), kind = "close"})
    local tabW = P.WIDTH / 2
    for i = 1, 2 do
        table.insert(hits, {x = x0 + px((i - 1) * tabW), y = top - py(y + P.TAB_H), w = px(tabW), h = py(P.TAB_H), kind = "tab", tab = i})
    end
    y = y + P.TAB_H

    if P.tab == 1 then
        y = y + P.STATUS_H
        local colW = (P.WIDTH - 3 * P.PAD) / 2
        local col = 0
        for _, def in ipairs(P.getActions()) do
            if def.wide then
                if col == 1 then
                    col = 0
                    y = y + P.ROW_H + 2
                end
                table.insert(hits, {x = x0 + px(P.PAD), y = top - py(y + P.ROW_H), w = px(P.WIDTH - 2 * P.PAD), h = py(P.ROW_H - 3), kind = "action", def = def})
                y = y + P.ROW_H + 2
            else
                table.insert(hits, {x = x0 + px(P.PAD + col * (colW + P.PAD)), y = top - py(y + P.ROW_H), w = px(colW), h = py(P.ROW_H - 3), kind = "action", def = def})
                col = col + 1
                if col == 2 then
                    col = 0
                    y = y + P.ROW_H + 2
                end
            end
        end
        if col == 1 then
            y = y + P.ROW_H + 2
        end
        y = y + 26
    else
        for _, row in ipairs(P.getSettingRows()) do
            if row.group then
                y = y + P.GROUP_H
            else
                table.insert(hits, {x = x0 + px(P.PAD), y = top - py(y + P.ROW_H), w = px(P.WIDTH - 2 * P.PAD), h = py(P.ROW_H - 2), kind = "row", row = row})
                y = y + P.ROW_H
            end
        end
        y = y + 8
    end
    return hits, y
end

local function inside(b, x, y)
    return x >= b.x and x <= b.x + b.w and y >= b.y and y <= b.y + b.h
end

-- ---------------------------------------------------------------- input

function P.onCtxClose(self, actionName, inputValue)
    if P.state == 1 then
        P.setState(0)
    end
end

function P.setContext(on)
    if on and not P.ctxOn then
        local ok = pcall(function()
            g_inputBinding:setContext("FAI_PANEL_CONTEXT", true, false)
            for _, an in ipairs({"FAI_PANEL", "MENU_BACK"}) do
                local a = InputAction[an]
                if a ~= nil then
                    local _, eventId = g_inputBinding:registerActionEvent(a, P, P.onCtxClose, false, true, false, true)
                    if eventId ~= nil then
                        g_inputBinding:setActionEventTextVisibility(eventId, false)
                    end
                end
            end
        end)
        P.ctxOn = ok
    elseif not on and P.ctxOn then
        pcall(function()
            g_inputBinding:removeActionEventsByTarget(P)
            g_inputBinding:revertContext(true)
        end)
        P.ctxOn = false
    end
end

function P.setCursor(on)
    if on and not P.cursorOn then
        P.setContext(true)
        g_inputBinding:setShowMouseCursor(true)
        P.cursorOn = true
    elseif not on and P.cursorOn then
        g_inputBinding:setShowMouseCursor(false)
        P.setContext(false)
        P.cursorOn = false
    end
end

function P.setState(state)
    P.state = state
    P.dragging = false
    P.setCursor(state == 1)
end

function P.toggle()
    P.setState(P.state == 1 and 0 or 1)
end

function ForestryAI:onActionPanel(actionName, inputValue)
    P.toggle()
end

if ForestryAI ~= nil and ForestryAI.ACTIONS ~= nil then
    table.insert(ForestryAI.ACTIONS, {name = "FAI_PANEL", callback = "onActionPanel"})
end

function P:mouseEvent(posX, posY, isDown, isUp, button)
    P.mouseX = posX
    P.mouseY = posY
    if P.state ~= 1 then
        return
    end
    if P.dragging then
        if isUp and button == Input.MOUSE_BUTTON_LEFT then
            P.dragging = false
        else
            P.left = math.max(0, math.min(1 - px(P.WIDTH), posX - P.dragDX))
            P.top = math.max(py(P.TITLE_H), math.min(1, posY + P.dragDY))
        end
        return
    end
    if isDown and button == Input.MOUSE_BUTTON_LEFT then
        for _, b in ipairs((P.layout())) do
            if inside(b, posX, posY) then
                if b.kind == "close" then
                    P.setState(0)
                elseif b.kind == "tab" then
                    P.tab = b.tab
                elseif b.kind == "action" then
                    b.def.click()
                elseif b.kind == "row" then
                    b.row.change(posX < b.x + b.w - px(75) and -1 or 1)
                end
                return
            end
        end
        if posX >= P.left and posX <= P.left + px(P.WIDTH) and posY <= P.top and posY >= P.top - py(P.TITLE_H) then
            P.dragging = true
            P.dragDX = posX - P.left
            P.dragDY = P.top - posY
        end
    end
end

function P:update(dt)
    if P.state == 0 then
        return
    end
    local guiOpen = g_gui ~= nil and g_gui:getIsGuiVisible()
    local inVehicle = g_currentMission ~= nil and g_currentMission.controlledVehicle ~= nil
    if guiOpen or inVehicle then
        P.setState(0)
    end
end

-- ---------------------------------------------------------------- drawing

local function statusWord()
    if ForestryAI.running then
        return T("fai_working", "WORKING"), C.green
    end
    local st = string.lower(ForestryAI.status or "")
    if string.find(st, "stop", 1, true) then
        return T("fai_stopped", "STOPPED"), C.orangeDark
    end
    return T("fai_idle", "IDLE"), C.beige
end

local function drawButton(b, label, hover, primary, running)
    local base, a = C.greenDark, 0.95
    if primary then
        base = running and C.orangeDark or C.highlight
    end
    if hover then
        base = primary and (running and {0.7, 0.09, 0.01} or C.green) or C.highlight
    end
    rect(b.x, b.y, b.w, b.h, base, a)
    rect(b.x, b.y, b.w, py(1), hover and C.light or C.highlight, hover and 0.6 or 0.5)
    text(b.x + b.w * 0.5, b.y + b.h * 0.5, py(13), string.upper(clip(label, py(13), b.w - px(8), true)), hover and C.white or C.light, RenderText.ALIGN_CENTER, true)
end

function P.drawWindow()
    local hits, height = P.layout()
    local x0, top = P.left, P.top
    local w, h = px(P.WIDTH), py(height)
    local a = alpha()

    rect(x0, top - h, w, h, C.mainGrey, a * 0.96)
    rect(x0, top - h, w, py(2), C.highlight, 1)
    rect(x0, top - py(P.TITLE_H), w, py(P.TITLE_H), C.greenDark, 1)
    rect(x0, top - py(P.TITLE_H), w, py(2), C.highlight, 1)
    text(x0 + px(P.PAD), top - py(P.TITLE_H * 0.5), py(16), T("fai_title", "FORESTRY AI"), C.light, RenderText.ALIGN_LEFT, true)

    for _, b in ipairs(hits) do
        local hover = inside(b, P.mouseX, P.mouseY)
        if b.kind == "close" then
            rect(b.x, b.y, b.w, b.h, hover and C.orangeDark or C.mainDark, 0.9)
            text(b.x + b.w * 0.5, b.y + b.h * 0.5, py(14), "X", C.light, RenderText.ALIGN_CENTER, true)
        elseif b.kind == "tab" then
            local sel = P.tab == b.tab
            rect(b.x, b.y, b.w, b.h, sel and C.mainDark or C.greenDark, sel and 0.95 or 0.7)
            if sel then
                rect(b.x, b.y, b.w, py(3), C.green, 1)
            elseif hover then
                rect(b.x, b.y, b.w, py(2), C.highlight, 1)
            end
            local label = b.tab == 1 and T("fai_tab_control", "Control") or T("fai_tab_settings", "Settings")
            text(b.x + b.w * 0.5, b.y + b.h * 0.5, py(13), string.upper(label), sel and C.light or C.beige, RenderText.ALIGN_CENTER, true)
        elseif b.kind == "action" then
            drawButton(b, b.def.label(), hover, b.def.primary, ForestryAI.running)
        end
    end

    local y = top - py(P.TITLE_H + P.TAB_H)
    if P.tab == 1 then
        local word, col = statusWord()
        local sy = y - py(P.STATUS_H * 0.5)
        rect(x0 + px(P.PAD), y - py(P.STATUS_H - 4), px(8), py(8), col, 1)
        text(x0 + px(P.PAD + 14), sy, py(12), word, col, RenderText.ALIGN_LEFT, true)
        local info = string.format("%s %d  |  %s %d", T("fai_marked", "MARKED"), #ForestryAI.marks, T("fai_piles", "PILES"), #ForestryAI.piles)
        text(x0 + w - px(P.PAD), sy, py(12), info, C.lightBeige, RenderText.ALIGN_RIGHT, false)
        local hintY = top - h + py(14)
        text(x0 + px(P.PAD), hintY, py(11), clip(T("fai_hint", "Aim at a tree or a spot first, then click the button."), py(11), w - px(2 * P.PAD), false), C.beige, RenderText.ALIGN_LEFT, false)
    else
        local rowY = y
        local alt = false
        for _, row in ipairs(P.getSettingRows()) do
            if row.group then
                rowY = rowY - py(P.GROUP_H)
                text(x0 + px(P.PAD), rowY + py(P.GROUP_H * 0.45), py(13), string.upper(row.group), C.green, RenderText.ALIGN_LEFT, true)
                rect(x0 + px(P.PAD), rowY + py(2), w - px(2 * P.PAD), py(1), C.darkBeige, 0.5)
                alt = false
            else
                rowY = rowY - py(P.ROW_H)
                local b = {x = x0 + px(P.PAD), y = rowY, w = w - px(2 * P.PAD), h = py(P.ROW_H - 2)}
                local hover = inside(b, P.mouseX, P.mouseY)
                rect(b.x, b.y, b.w, b.h, hover and C.greyLight or C.listItem, hover and 0.9 or (alt and 0.9 or 0.6))
                if hover then
                    rect(b.x, b.y, px(3), b.h, C.green, 1)
                end
                alt = not alt
                text(b.x + px(10), b.y + b.h * 0.5, py(13), row.label, C.light, RenderText.ALIGN_LEFT, false)
                local vw = px(150)
                local vx = b.x + b.w - vw
                text(vx + px(10), b.y + b.h * 0.5, py(14), "<", hover and C.green or C.darkBeige, RenderText.ALIGN_CENTER, true)
                text(vx + vw - px(10), b.y + b.h * 0.5, py(14), ">", hover and C.green or C.darkBeige, RenderText.ALIGN_CENTER, true)
                text(vx + vw * 0.5, b.y + b.h * 0.5, py(13), clip(row.value(), py(13), vw - px(36), true), C.white, RenderText.ALIGN_CENTER, true)
            end
        end
    end
end

function P.hudVisible()
    if P.ui.hud == 3 then
        return false
    elseif P.ui.hud == 2 then
        return true
    end
    return ForestryAI.running or #ForestryAI.marks > 0 or #ForestryAI.piles > 0
end

function P.drawHud()
    local w, h = px(250), py(86)
    local m = px(16)
    local mv = py(16)
    local x, y
    if P.ui.pos == 1 or P.ui.pos == 3 then
        x = m
    else
        x = 1 - w - m
    end
    if P.ui.pos == 1 or P.ui.pos == 2 then
        y = 1 - h - mv - py(40)
    else
        y = mv + py(180)
    end
    local a = alpha()
    rect(x, y, w, h, C.mainGrey, a * 0.92)
    rect(x, y + h - py(2), w, py(2), C.highlight, 1)
    rect(x, y + h - py(26), w, py(24), C.greenDark, 1)
    text(x + px(10), y + h - py(14), py(13), T("fai_title", "FORESTRY AI"), C.light, RenderText.ALIGN_LEFT, true)
    local word, col = statusWord()
    text(x + w - px(10), y + h - py(14), py(12), word, col, RenderText.ALIGN_RIGHT, true)

    local cells = {
        {T("fai_marked", "MARKED"), tostring(#ForestryAI.marks)},
        {T("fai_piles", "PILES"), tostring(#ForestryAI.piles)},
        {T("fai_log", "LOG"), string.format("%.0f m", ForestryAI.logLength or 0)},
        {T("fai_crew", "CREW"), tostring(ForestryAI.settings.crew)}
    }
    local cw = w / 4
    for i, cell in ipairs(cells) do
        local cx = x + (i - 0.5) * cw
        text(cx, y + py(34), py(15), cell[2], C.white, RenderText.ALIGN_CENTER, true)
        text(cx, y + py(18), py(10), cell[1], C.beige, RenderText.ALIGN_CENTER, false)
    end
    local st = clip(ForestryAI.status or "", py(10), w - px(16), false)
    text(x + px(8), y + py(6), py(10), st, C.lightBeige, RenderText.ALIGN_LEFT, false)
end

function P:draw()
    if g_currentMission == nil or g_noHudModeEnabled then
        return
    end
    if g_gui ~= nil and g_gui:getIsGuiVisible() then
        return
    end
    if P.state == 1 then
        P.drawWindow()
    elseif P.hudVisible() then
        P.drawHud()
    end
end

function P:deleteMap()
    P.setCursor(false)
    P.state = 0
end

addModEventListener(ForestryAIPanel)
