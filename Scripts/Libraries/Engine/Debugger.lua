--- In-game object inspector: pick, drag, tune and export sprites while the game runs (F3 or Ctrl+D).

if (_RELEASED) then
    return {}
end

local FONT_SIZE       = 13
local PANEL_THICKNESS = 2
local CANVAS_WIDTH    = 640

local LEFT  = { x = 4,   y = 18, w = 194, h = 442 }
local RIGHT = { x = 438, y = 18, w = 198, h = 442 }

local ROW_H     = 22
local ROW_COUNT = 18
local LIST_TOP  = 47
local ROW_X     = LEFT.x + 6
local ROW_W     = LEFT.w - 12

local FIELD_TOP       = 74
local FIELD_H         = 23
local FIELD_HEIGHT    = 22
local FIELD_LABEL_X   = RIGHT.x + 8
local FIELD_BOX_X     = RIGHT.x + 62
local FIELD_BOX_W     = RIGHT.w - 70

local ACTION_TOP = 240
local ACTION_H   = 20
local ACTION_W   = 90
local ACTION_DX  = 96
local ACTION_DY  = 22

local SWATCH_TOP  = 372
local SWATCH_SIZE = 12
local SWATCH_GAP  = 2
local SWATCH_COLS = 6

local HANDLE_RADIUS  = 6
local DRAG_THRESHOLD = 2
local LIST_LIMIT     = 200
local SCAN_INTERVAL  = 1.5
local MESSAGE_TIME   = 3

local LAYER_PANEL  = 4000
local LAYER_LABEL  = 4001
local LAYER_ROW    = 4010
local LAYER_FIELD  = 4060
local LAYER_ACTION = 4100

local COL_DIM   = { 0.62, 0.62, 0.62 }
local COL_TEXT  = { 1, 1, 1 }
local COL_WARN  = { 1, 0.45, 0.4 }
local COL_SEL   = { 1, 0.28, 0.28 }
local COL_SHADE = { 0, 0, 0, 0.72 }

local CORNER_COLORS = {
    { 1, 0.3, 0.3 },
    { 0.3, 1, 0.3 },
    { 0.3, 0.3, 1 },
    { 1, 1, 0.3 },
}

local CORNER_NAMES = { "p1", "p2", "p3", "p4" }

local SWATCHES = {
    { 1, 1, 1 }, { 0.9, 0.9, 0.9 }, { 0.7, 0.7, 0.7 }, { 0.5, 0.5, 0.5 }, { 0.3, 0.3, 0.3 }, { 0, 0, 0 },
    { 1, 0.5, 0.5 }, { 1, 0, 0 }, { 0.6, 0, 0 }, { 1, 0.75, 0.4 }, { 1, 0.5, 0 }, { 0.6, 0.3, 0 },
    { 1, 1, 0.6 }, { 1, 1, 0 }, { 0.6, 1, 0.2 }, { 0, 0.8, 0 }, { 0, 0.5, 0 }, { 0.3, 1, 1 },
    { 0, 0.6, 1 }, { 0, 0.2, 0.8 }, { 0.6, 0.7, 1 }, { 0.8, 0.5, 1 }, { 0.6, 0, 1 }, { 1, 0.4, 1 },
}

local FIELDS = {
    { key = "x",        label = "X",     fmt = "%.2f" },
    { key = "y",        label = "Y",     fmt = "%.2f" },
    { key = "xscale",   label = "SX",    fmt = "%.2f" },
    { key = "yscale",   label = "SY",    fmt = "%.2f" },
    { key = "rotation", label = "ROT",   fmt = "%.1f" },
    { key = "alpha",    label = "ALPHA",  fmt = "%.2f" },
}

local ACTIONS

local dbgFont

---@class DebuggerModule
---@field active boolean Overlay is open.
---@field selected Sprite|nil Object under edit.
---@field objects Sprite[] Selectable sprites, topmost first.
---@field hideUi boolean Panels hidden, selection chrome only.
local inspector = {
    active = false,
    hideUi = false,
    selected = nil,
    objects = {},
    total = 0,
    scroll = 0,
    drag = nil,
    focus = nil,
    entries = {},
    ui = nil,
    mouse = { x = -1, y = -1 },
    scene = nil,
    scenePausing = false,
    allowPlayerInput = true,
    clock = 0,
    lastScan = 0,
    message = nil,
    messageTime = 0,
    pathText = nil,
    dirText = nil,
    countText = nil,
}

---@return love.Font
local function font()
    if (not dbgFont) then
        dbgFont = Fonts.New("determination_mono.ttf", FONT_SIZE, "mono")
        dbgFont:setFilter("nearest", "nearest")
    end
    return dbgFont
end

---@param v number
---@param lo number
---@param hi number
---@return number
local function clamp(v, lo, hi)
    if (v < lo) then return lo end
    if (v > hi) then return hi end
    return v
end

---@param path string|nil
---@return string
local function basename(path)
    local name = tostring(path or "?")
    return name:match("([^/\\]+)$") or name
end

---@param value any
---@param pattern string
---@return string
local function fmtNumber(value, pattern)
    local v = tonumber(value)
    if (v == nil) then return "-" end
    return string.format(pattern, v)
end

---@param value any
---@return string
local function codeNumber(value)
    local v = tonumber(value) or 0
    if (v == math.floor(v)) then
        return string.format("%d", v)
    end
    local text = string.format("%.4f", v)
    text = text:gsub("0+$", "")
    return (text:gsub("%.$", ""))
end

---@param mx number
---@param my number
---@param rect table
---@return boolean
local function inside(mx, my, rect)
    return mx >= rect.x and mx <= rect.x + rect.w and my >= rect.y and my <= rect.y + rect.h
end

---@param text string
---@param maxWidth number
---@return string
local function fitText(text, maxWidth)
    local f = font()
    if (maxWidth <= 0) then return "" end
    if (f:getWidth(text) <= maxWidth) then return text end

    local cut = #text
    while (cut > 1) do
        cut = cut - 1
        local nextByte = text:byte(cut + 1)
        while (cut > 1 and nextByte and nextByte >= 0x80 and nextByte < 0xC0) do
            cut = cut - 1
            nextByte = text:byte(cut + 1)
        end
        local candidate = text:sub(1, cut) .. "~"
        if (f:getWidth(candidate) <= maxWidth) then return candidate end
    end
    return "~"
end

---@param text string
---@param x number
---@param y number
---@param color table
local function drawText(text, x, y, color)
    SE.graphics.setColor(color[1], color[2], color[3], color[4] or 1)
    SE.graphics.setFont(font())
    SE.graphics.print(text, math.floor(x), math.floor(y))
    SE.graphics.setColor(1, 1, 1, 1)
end

---@param text string
---@param x number
---@param y number
---@param color table
local function drawPlate(text, x, y, color)
    local w = font():getWidth(text) + 6
    SE.graphics.setColor(0, 0, 0, 0.72)
    SE.graphics.rectangle("fill", math.floor(x) - 3, math.floor(y) - 2, w, FONT_SIZE + 4)
    drawText(text, x, y, color)
end

---@param obj Sprite
---@return number left
---@return number top
---@return number right
---@return number bottom
local function plainBounds(obj)
    local ox, oy = 0, 0
    if (obj.GetPivotOffset) then
        ox, oy = obj:GetPivotOffset()
    end
    local sx = obj.xscale or 1
    local sy = obj.yscale or 1
    local l = (obj.x or 0) - ox * sx
    local t = (obj.y or 0) - oy * sy
    local w = (obj.width or 0) * sx
    local h = (obj.height or 0) * sy
    if (w < 0) then l = l + w; w = -w end
    if (h < 0) then t = t + h; h = -h end
    return l, t, l + w, t + h
end

---@param obj Sprite
---@return number left
---@return number top
---@return number right
---@return number bottom
local function objectBounds(obj)
    local fp = obj._four_point
    if (fp and fp.enabled and fp.p1 and fp.p2 and fp.p3 and fp.p4) then
        local l = math.min(fp.p1[1], fp.p2[1], fp.p3[1], fp.p4[1])
        local t = math.min(fp.p1[2], fp.p2[2], fp.p3[2], fp.p4[2])
        local r = math.max(fp.p1[1], fp.p2[1], fp.p3[1], fp.p4[1])
        local b = math.max(fp.p1[2], fp.p2[2], fp.p3[2], fp.p4[2])
        return l, t, r, b
    end
    return plainBounds(obj)
end

---@param obj Sprite
---@param cx number
---@param cy number
---@return boolean
local function objectContains(obj, cx, cy)
    local l, t, r, b = objectBounds(obj)
    return cx >= l and cx <= r and cy >= t and cy <= b
end

---@return integer
local function objectLayer(obj)
    local v = obj.layer
    if (type(v) == "number") then return v end
    return tonumber(v) or 0
end

---@return Sprite[]
local function collectObjects()
    local activeById = {}
    for _, layer in ipairs(Layers.layers) do
        activeById[layer._id] = layer._active
    end

    local list = {}
    for _, obj in ipairs(Layers.objects) do
        if (obj.type == "object" and obj.visible and not obj.debugger_ignored) then
            local skip = (obj._layer_id ~= nil and activeById[obj._layer_id] == false)
            if (not skip) then
                list[#list + 1] = obj
            end
        end
    end

    table.sort(list, function (a, b)
        local la, lb = objectLayer(a), objectLayer(b)
        if (la ~= lb) then return la > lb end
        return (a._id or 0) > (b._id or 0)
    end)
    return list
end

---@param label GUI.Label
---@param text string
---@param field string
local function setLabel(label, text, field)
    if (inspector[field] ~= text) then
        inspector[field] = text
        label:SetText(text)
    end
end

---@param text string
---@param x number
---@param y number
---@param layer number
---@param wrap number|nil
---@return GUI.Label
local function newLabel(text, x, y, layer, wrap)
    local lbl = GUI.Label.New(text, { x, y }, layer)
    lbl:SetFontSize(FONT_SIZE)
    lbl:SetColor(COL_TEXT[1], COL_TEXT[2], COL_TEXT[3])
    if (wrap) then lbl:SetWrapWidth(wrap) end
    return lbl
end

---@return integer
local function captureStart()
    return #Layers.external_draws
end

---@param from integer
---@param into table
local function captureEnd(from, into)
    for i = from + 1, #Layers.external_draws do
        into[#into + 1] = Layers.external_draws[i]
    end
    for i = #Layers.external_draws, from + 1, -1 do
        Layers.remove_external(Layers.external_draws[i])
    end
    table.sort(into, function (a, b)
        if (a.layer ~= b.layer) then return a.layer < b.layer end
        return (a._id or 0) < (b._id or 0)
    end)
end

---@param obj Sprite|nil
local function refreshRows(obj)
    local ui = inspector.ui
    if (not ui) then return end

    for i = 1, ROW_COUNT do
        local entry = inspector.objects[inspector.scroll + i]
        local btn = ui.rows[i]
        if (entry) then
            btn:SetText((entry._id or 0) .. " " .. fitText(basename(entry.path), ROW_W - 46))
            btn:SetSelected(entry == obj)
        else
            btn:SetText("")
            btn:SetSelected(false)
        end
    end

    local extra = inspector.total - #inspector.objects
    local count = tostring(inspector.total)
    if (extra > 0) then
        count = count .. " (" .. extra .. " hidden)"
    end
    setLabel(ui.count, count, "countText")
end

---@param obj Sprite|nil
local function syncFields(obj)
    local ui = inspector.ui
    if (not ui) then return end

    for i = 1, #ui.fields do
        local entry = ui.fields[i]
        if (entry.input ~= inspector.focus) then
            local text = ""
            if (obj) then
                text = fmtNumber(obj[entry.def.key], entry.def.fmt)
            end
            if (entry.input:GetText() ~= text) then
                entry.input:SetText(text)
            end
        end
    end

    local name, folder = "-", ""
    if (obj) then
        local path = tostring(obj.path or "?")
        name = fitText(basename(path), RIGHT.w - 16)
        local dir = path:match("^(.*)[/\\][^/\\]*$")
        folder = dir and fitText(dir, RIGHT.w - 16) or ""
    else
        name = "click a sprite"
    end
    setLabel(ui.pathName, name, "pathText")
    setLabel(ui.pathDir, folder, "dirText")

    if (ui.swatchTitle) then
        ui.swatchTitle:SetAlpha((obj and obj.color) and 1 or 0)
    end
end

---@param obj Sprite|nil
local function selectObject(obj)
    inspector.selected = obj
    syncFields(obj)
    refreshRows(obj)
end

---@param obj Sprite|nil
local function revealObject(obj)
    if (not obj) then return end
    for i, entry in ipairs(inspector.objects) do
        if (entry == obj) then
            inspector.scroll = clamp(i - math.floor(ROW_COUNT / 2), 0, math.max(0, #inspector.objects - ROW_COUNT))
            return
        end
    end
end

local function refreshCandidates()
    local list = collectObjects()
    inspector.total = #list
    local capped = {}
    for i = 1, math.min(#list, LIST_LIMIT) do
        capped[i] = list[i]
    end
    inspector.objects = capped

    if (inspector.selected and not Layers.find_by_id(inspector.selected._id or -1)) then
        inspector.selected = nil
        syncFields(nil)
    end

    inspector.scroll = clamp(inspector.scroll, 0, math.max(0, #capped - ROW_COUNT))
    refreshRows(inspector.selected)
end

---@param text string
local function notify(text)
    inspector.message = text
    inspector.messageTime = MESSAGE_TIME
    print("[Debugger] " .. text)
end

---@param obj Sprite
local function exportObject(obj)
    local lines = {}
    lines[#lines + 1] = "-- Exported by Debugger"
    lines[#lines + 1] = "local spr = Sprites.CreateSprite(\"" .. tostring(obj.path) .. "\", " ..
        codeNumber(obj.layer) .. ")"
    lines[#lines + 1] = "spr:MoveTo(" .. codeNumber(obj.x) .. ", " .. codeNumber(obj.y) .. ")"
    lines[#lines + 1] = "spr:Scale(" .. codeNumber(obj.xscale) .. ", " .. codeNumber(obj.yscale) .. ")"
    lines[#lines + 1] = "spr.rotation = " .. codeNumber(obj.rotation)
    lines[#lines + 1] = "spr.alpha = " .. codeNumber(obj.alpha)
    if (obj.color) then
        lines[#lines + 1] = "spr.color = {" .. codeNumber(obj.color[1]) .. ", " ..
            codeNumber(obj.color[2]) .. ", " .. codeNumber(obj.color[3]) .. "}"
    end
    lines[#lines + 1] = "spr.visible = " .. tostring(obj.visible ~= false)

    local fp = obj._four_point
    if (fp and fp.enabled and fp.p1 and fp.p2 and fp.p3 and fp.p4) then
        lines[#lines + 1] = "spr:SetFourPointMode(true)"
        lines[#lines + 1] = "spr:SetFourPoint("
        lines[#lines + 1] = "    " .. codeNumber(fp.p1[1]) .. ", " .. codeNumber(fp.p1[2]) .. ",  -- top-left"
        lines[#lines + 1] = "    " .. codeNumber(fp.p2[1]) .. ", " .. codeNumber(fp.p2[2]) .. ",  -- top-right"
        lines[#lines + 1] = "    " .. codeNumber(fp.p3[1]) .. ", " .. codeNumber(fp.p3[2]) .. ",  -- bottom-left"
        lines[#lines + 1] = "    " .. codeNumber(fp.p4[1]) .. ", " .. codeNumber(fp.p4[2]) .. "   -- bottom-right"
        lines[#lines + 1] = ")"
    end

    local code = table.concat(lines, "\n")
    print("=== Exported object ===")
    print(code)
    print("=== End export ===")

    local file, err = io.open("Debug/exported_object.lua", "w")
    if (file) then
        file:write(code)
        file:close()
        notify("exported to Debug/exported_object.lua")
    else
        notify("export failed: " .. tostring(err))
    end
end

local function actFlipX()
    local obj = inspector.selected
    if (obj) then obj.xscale = -(obj.xscale or 1) end
end

local function actFlipY()
    local obj = inspector.selected
    if (obj) then obj.yscale = -(obj.yscale or 1) end
end

local function actRotateLeft()
    local obj = inspector.selected
    if (obj) then obj.rotation = (obj.rotation or 0) - 90 end
end

local function actRotateRight()
    local obj = inspector.selected
    if (obj) then obj.rotation = (obj.rotation or 0) + 90 end
end

local function actFourPoint()
    local obj = inspector.selected
    if (not obj or not obj._four_point) then return end

    local fp = obj._four_point
    if (not fp.enabled) then
        local flat = (fp.p1[1] == 0 and fp.p1[2] == 0)
            and (fp.p2[1] == 0 and fp.p2[2] == 0)
            and (fp.p3[1] == 0 and fp.p3[2] == 0)
            and (fp.p4[1] == 0 and fp.p4[2] == 0)
        if (flat) then
            local l, t, r, b = plainBounds(obj)
            fp.p1 = { l, t }
            fp.p2 = { r, t }
            fp.p3 = { l, b }
            fp.p4 = { r, b }
        end
    end
    fp.enabled = not fp.enabled
end

local function actResetCorners()
    local obj = inspector.selected
    if (not obj or not obj._four_point) then return end

    local l, t, r, b = plainBounds(obj)
    obj._four_point.p1 = { l, t }
    obj._four_point.p2 = { r, t }
    obj._four_point.p3 = { l, b }
    obj._four_point.p4 = { r, b }
end

local function actClone()
    local obj = inspector.selected
    if (not obj) then return end

    local copy = Sprites.CreateSprite(obj.path, obj.layer)
    if (type(copy) ~= "table" or copy.width == nil) then
        notify("clone failed")
        return
    end

    copy.x = obj.x
    copy.y = obj.y
    copy.xscale = obj.xscale
    copy.yscale = obj.yscale
    copy.rotation = obj.rotation
    copy.alpha = obj.alpha
    copy.visible = obj.visible
    if (obj.color) then
        copy.color = { obj.color[1], obj.color[2], obj.color[3] }
    end
    if (obj.xpivot and copy.xpivot ~= nil) then
        copy.xpivot = obj.xpivot
        copy.ypivot = obj.ypivot
        copy.xpivot_px = obj.xpivot_px
        copy.ypivot_px = obj.ypivot_px
    end

    local fp = obj._four_point
    if (fp and fp.enabled and fp.p1 and fp.p2 and fp.p3 and fp.p4) then
        copy:SetFourPointMode(true)
        copy:SetFourPoint(fp.p1[1], fp.p1[2], fp.p2[1], fp.p2[2],
            fp.p3[1], fp.p3[2], fp.p4[1], fp.p4[2])
    end

    refreshCandidates()
    selectObject(copy)
    revealObject(copy)
    refreshRows(copy)
    notify("cloned #" .. tostring(obj._id) .. " as #" .. tostring(copy._id))
end

local function actExport()
    local obj = inspector.selected
    if (obj) then exportObject(obj) end
end

local function actDelete()
    local obj = inspector.selected
    if (not obj) then return end
    local id = obj._id
    obj:Destroy()
    inspector.selected = nil
    refreshCandidates()
    syncFields(nil)
    notify("deleted #" .. tostring(id))
end

local function actPause()
    local scene = Scenes.current
    if (not scene) then return end
    scene.pausing = not scene.pausing
    local btn = inspector.ui and inspector.ui.actionByKey and inspector.ui.actionByKey.pause
    if (btn) then
        btn:SetText(scene.pausing and "Resume" or "Pause")
        btn:SetSelected(scene.pausing == true)
    end
end

ACTIONS = {
    { key = "flipx",   text = "Flip X",   run = actFlipX },
    { key = "flipy",   text = "Flip Y",   run = actFlipY },
    { key = "rotl",    text = "Rot -90",  run = actRotateLeft },
    { key = "rotr",    text = "Rot +90",  run = actRotateRight },
    { key = "four",    text = "4-Point",  run = actFourPoint },
    { key = "reset",   text = "Reset 4P", run = actResetCorners },
    { key = "clone",   text = "Clone",    run = actClone },
    { key = "export",  text = "Export",   run = actExport },
    { key = "delete",  text = "Delete",   run = actDelete },
    { key = "pause",   text = "Pause",    run = actPause },
}

---@param def table
---@param input GUI.TextInput
local function submitField(def, input)
    local obj = inspector.selected
    input:Blur()
    if (inspector.focus == input) then inspector.focus = nil end
    if (not obj) then return end

    local value = tonumber(input:GetText())
    if (value == nil) then
        syncFields(obj)
        return
    end
    if (def.key == "alpha") then
        value = clamp(value, 0, 1)
    end
    obj[def.key] = value
    input:SetText(string.format(def.fmt, value))
end

local function buildUi()
    local entries = {}
    local ui = {
        windows = {},
        labels = {},
        rows = {},
        fields = {},
        actions = {},
        actionByKey = {},
        entries = entries,
    }

    local from = captureStart()
    local border = GUI.primitives.mainColor()

    ui.leftWindow = GUI.Window.New {
        x = LEFT.x, y = LEFT.y, w = LEFT.w, h = LEFT.h,
        thickness = PANEL_THICKNESS, outer = border, inner = { 0, 0, 0 },
        layer = LAYER_PANEL,
    }
    ui.rightWindow = GUI.Window.New {
        x = RIGHT.x, y = RIGHT.y, w = RIGHT.w, h = RIGHT.h,
        thickness = PANEL_THICKNESS, outer = border, inner = { 0, 0, 0 },
        layer = LAYER_PANEL,
    }
    ui.windows[1] = ui.leftWindow
    ui.windows[2] = ui.rightWindow

    ui.leftTitle = newLabel("OBJECTS", LEFT.x + 8, LEFT.y + 6, LAYER_LABEL)
    ui.count = newLabel("-", LEFT.x + LEFT.w - 8, LEFT.y + 6, LAYER_LABEL)
    ui.count:SetAlign("right")

    for i = 1, ROW_COUNT do
        ui.rows[i] = GUI.Button.New {
            x = ROW_X,
            y = LIST_TOP + (i - 1) * ROW_H + 4,
            w = ROW_W,
            h = ROW_H - 4,
            text = "",
            fontSize = FONT_SIZE,
            layer = LAYER_ROW + i,
        }
    end

    ui.rightTitle = newLabel("INSPECTOR", RIGHT.x + 8, RIGHT.y + 6, LAYER_LABEL)
    ui.pathName = newLabel("-", RIGHT.x + 8, RIGHT.y + 24, LAYER_LABEL)
    ui.pathDir = newLabel("", RIGHT.x + 8, RIGHT.y + 39, LAYER_LABEL)
    ui.pathDir:SetColor(COL_DIM[1], COL_DIM[2], COL_DIM[3])

    for i, def in ipairs(FIELDS) do
        local y = FIELD_TOP + (i - 1) * FIELD_H
        local label = newLabel(def.label, FIELD_LABEL_X, y + 4, LAYER_LABEL)
        label:SetColor(COL_DIM[1], COL_DIM[2], COL_DIM[3])

        local input = GUI.TextInput.New {
            x = FIELD_BOX_X,
            y = y,
            w = FIELD_BOX_W,
            h = FIELD_HEIGHT,
            thickness = 2,
            maxLen = 14,
            fontSize = FONT_SIZE,
            layer = LAYER_FIELD + (i - 1) * 4,
            onSubmit = function (self)
                submitField(def, self)
            end,
        }
        ui.fields[i] = { def = def, input = input, label = label }
    end

    ui.actionTitle = newLabel("ACTIONS", RIGHT.x + 8, ACTION_TOP - 18, LAYER_LABEL)
    for i, act in ipairs(ACTIONS) do
        local col = (i - 1) % 2
        local row = math.floor((i - 1) / 2)
        local btn = GUI.Button.New {
            x = RIGHT.x + 8 + col * ACTION_DX,
            y = ACTION_TOP + row * ACTION_DY + 4,
            w = ACTION_W, h = ACTION_H,
            text = act.text, fontSize = FONT_SIZE,
            layer = LAYER_ACTION + i,
            onSelect = function ()
                act.run()
                syncFields(inspector.selected)
                refreshRows(inspector.selected)
            end,
        }
        ui.actions[i] = btn
        ui.actionByKey[act.key] = btn
    end

    ui.swatchTitle = newLabel("COLOR", RIGHT.x + 8, SWATCH_TOP - 16, LAYER_LABEL)
    ui.swatchTitle:SetColor(COL_DIM[1], COL_DIM[2], COL_DIM[3])

    local pauseBtn = ui.actionByKey.pause
    if (pauseBtn and Scenes.current and Scenes.current.pausing) then
        pauseBtn:SetText("Resume")
        pauseBtn:SetSelected(true)
    end

    captureEnd(from, entries)

    ui.labels = {
        ui.leftTitle, ui.count,
        ui.rightTitle, ui.pathName, ui.pathDir,
        ui.actionTitle, ui.swatchTitle,
    }
    for _, entry in ipairs(ui.fields) do
        ui.labels[#ui.labels + 1] = entry.label
    end

    inspector.ui = ui
    inspector.entries = entries
    inspector.pathText = nil
    inspector.dirText = nil
    inspector.countText = nil
end

local function destroyUi()
    local ui = inspector.ui
    if (not ui) then return end

    if (inspector.focus) then
        inspector.focus:Blur()
        inspector.focus = nil
    end

    for _, win in ipairs(ui.windows) do win:Destroy() end
    for _, lbl in ipairs(ui.labels) do
        if (lbl) then lbl:Destroy() end
    end
    for _, row in ipairs(ui.rows) do row:Destroy() end
    for _, entry in ipairs(ui.fields) do entry.input:Destroy() end
    for _, btn in ipairs(ui.actions) do btn:Destroy() end

    inspector.ui = nil
    inspector.entries = {}
    inspector.pathText = nil
    inspector.dirText = nil
    inspector.countText = nil
end

local function togglePanels()
    if (inspector.hideUi) then
        inspector.hideUi = false
        buildUi()
        refreshCandidates()
        syncFields(inspector.selected)
    else
        inspector.hideUi = true
        destroyUi()
    end
end

local function closeInspector()
    if (not inspector.active) then return end

    local scene = inspector.scene
    if (scene and Scenes.current == scene) then
        scene.pausing = inspector.scenePausing
    end
    if (Keyboard and Keyboard.AllowPlayerInput) then
        Keyboard.AllowPlayerInput(inspector.allowPlayerInput)
    end
    inspector.scene = nil
    inspector.active = false
    inspector.drag = nil
    inspector.selected = nil
    destroyUi()
    print("[Debugger] closed")
end

local function openInspector()
    if (inspector.active) then return end

    inspector.active = true
    inspector.hideUi = false
    inspector.scene = Scenes.current
    inspector.scenePausing = (inspector.scene and inspector.scene.pausing) or false
    if (Keyboard and Keyboard.AllowPlayerInput) then
        inspector.allowPlayerInput = Keyboard.allowInput
        Keyboard.AllowPlayerInput(false)
    end
    inspector.selected = nil
    inspector.scroll = 0
    inspector.pathText = nil
    inspector.countText = nil
    inspector.message = nil
    inspector.messageTime = 0
    inspector.clock = 0
    inspector.lastScan = 0

    buildUi()
    refreshCandidates()
    syncFields(nil)

    print("[Debugger] opened (F3 toggles, F9 hides the panels)")
end

local function toggleInspector()
    if (inspector.active) then
        closeInspector()
    else
        openInspector()
    end
end

---@param mx number
---@param my number
---@return integer|nil slot
---@return integer|nil index
local function rowSlotAt(mx, my)
    if (not inside(mx, my, LEFT)) then return nil, nil end
    for i = 1, ROW_COUNT do
        local y = LIST_TOP + (i - 1) * ROW_H
        if (my >= y and my < y + ROW_H) then
            return i, inspector.scroll + i
        end
    end
    return nil, nil
end

---@param i integer
---@return number
---@return number
---@return number
---@return number
local function swatchRect(i)
    local col = (i - 1) % SWATCH_COLS
    local row = math.floor((i - 1) / SWATCH_COLS)
    local x = RIGHT.x + 8 + col * (SWATCH_SIZE + SWATCH_GAP)
    local y = SWATCH_TOP + row * (SWATCH_SIZE + SWATCH_GAP)
    return x, y, SWATCH_SIZE, SWATCH_SIZE
end

---@param cx number
---@param cy number
---@return integer|nil index
local function cornerAt(cx, cy)
    local obj = inspector.selected
    if (not obj) then return nil end
    local fp = obj._four_point
    if (not fp or not fp.enabled) then return nil end

    for i, name in ipairs(CORNER_NAMES) do
        local point = fp[name]
        if (point) then
            local dx, dy = cx - point[1], cy - point[2]
            if (dx * dx + dy * dy <= (HANDLE_RADIUS + 4) * (HANDLE_RADIUS + 4)) then
                return i
            end
        end
    end
    return nil
end

---@param mx number
---@param my number
---@return integer|nil
local function swatchAt(mx, my)
    if (not inside(mx, my, RIGHT)) then return nil end
    local obj = inspector.selected
    if (not obj or not obj.color) then return nil end

    for i = 1, #SWATCHES do
        local x, y, w, h = swatchRect(i)
        if (mx >= x and mx <= x + w and my >= y and my <= y + h) then
            return i
        end
    end
    return nil
end

---@param cx number
---@param cy number
local function handleCanvasPress(cx, cy)
    local corner = cornerAt(cx, cy)
    if (corner) then
        inspector.drag = { kind = "corner", index = corner, px = cx, py = cy }
        return
    end

    local picked = nil
    for _, obj in ipairs(inspector.objects) do
        if (objectContains(obj, cx, cy)) then
            picked = obj
            break
        end
    end

    selectObject(picked)
    if (picked) then
        revealObject(picked)
        inspector.drag = {
            kind = "move",
            obj = picked,
            px = cx,
            py = cy,
            moved = false,
        }
    else
        inspector.drag = nil
    end
end

---@param cx number
---@param cy number
local function handleListPress(cx, cy)
    local slot, index = rowSlotAt(cx, cy)
    if (slot and inspector.objects[index]) then
        local obj = inspector.objects[index]
        selectObject(obj)
        refreshRows(obj)
    end
end

---@param cx number
---@param cy number
local function handlePanelPress(cx, cy)
    local ui = inspector.ui
    if (not ui) then return end

    local swatch = swatchAt(cx, cy)
    if (swatch) then
        local obj = inspector.selected
        if (obj) then
            obj.color = { SWATCHES[swatch][1], SWATCHES[swatch][2], SWATCHES[swatch][3] }
        end
        return
    end

    for _, btn in ipairs(ui.actions) do
        if (btn:ContainsPoint(cx, cy)) then
            btn:Trigger()
            return
        end
    end

    for _, entry in ipairs(ui.fields) do
        if (entry.input:ContainsPoint(cx, cy)) then
            if (inspector.focus ~= entry.input) then
                if (inspector.focus) then inspector.focus:Blur() end
                inspector.focus = entry.input
                entry.input:Focus()
            end
            return
        end
    end
end

---@param cx number
---@param cy number
local function handleDrag(cx, cy)
    local drag = inspector.drag
    if (not drag) then return end

    if (drag.kind == "corner") then
        local obj = inspector.selected
        local fp = obj and obj._four_point
        if (fp and fp[CORNER_NAMES[drag.index]]) then
            fp[CORNER_NAMES[drag.index]][1] = cx
            fp[CORNER_NAMES[drag.index]][2] = cy
        end
        return
    end

    local obj = drag.obj
    if (not obj) then return end

    if (not drag.moved) then
        local dx, dy = cx - drag.px, cy - drag.py
        if (dx * dx + dy * dy < DRAG_THRESHOLD * DRAG_THRESHOLD) then
            return
        end
        drag.moved = true
    end

    local dx, dy = cx - drag.px, cy - drag.py
    drag.px, drag.py = cx, cy

    obj.x = (obj.x or 0) + dx
    obj.y = (obj.y or 0) + dy

    local fp = obj._four_point
    if (fp and fp.enabled and fp.p1) then
        for _, name in ipairs(CORNER_NAMES) do
            local point = fp[name]
            if (point) then
                point[1] = point[1] + dx
                point[2] = point[2] + dy
            end
        end
    end
end

local function updateHover()
    local ui = inspector.ui
    if (not ui) then return end

    local mx, my = inspector.mouse.x, inspector.mouse.y
    local slot = rowSlotAt(mx, my)
    for i, row in ipairs(ui.rows) do
        row:SetHovered(i == slot)
    end
    for _, btn in ipairs(ui.actions) do
        btn:SetHovered(btn:ContainsPoint(mx, my))
    end
end

local function drawEntries()
    local entries = inspector.entries
    for i = 1, #entries do
        entries[i].func()
    end
end

local function drawScrollBar()
    local count = #inspector.objects
    if (count <= ROW_COUNT) then return end

    local track = ROW_COUNT * ROW_H
    local bar = math.max(16, track * ROW_COUNT / count)
    local span = math.max(1, count - ROW_COUNT)
    local y = LIST_TOP + (track - bar) * clamp(inspector.scroll / span, 0, 1)

    SE.graphics.setColor(1, 1, 1, 0.32)
    SE.graphics.rectangle("fill", LEFT.x + LEFT.w - 7, math.floor(y), 3, math.floor(bar))
    SE.graphics.setColor(1, 1, 1, 1)
end

local function drawSwatches()
    local obj = inspector.selected
    if (not obj or not obj.color) then return end

    for i, color in ipairs(SWATCHES) do
        local x, y, w, h = swatchRect(i)
        SE.graphics.setColor(color[1], color[2], color[3], 1)
        SE.graphics.rectangle("fill", x, y, w, h)
        SE.graphics.setColor(0.45, 0.45, 0.45, 1)
        SE.graphics.rectangle("line", x, y, w, h)

        local current = obj.color
        if (current and math.abs((current[1] or 0) - color[1]) < 0.01
                and math.abs((current[2] or 0) - color[2]) < 0.01
                and math.abs((current[3] or 0) - color[3]) < 0.01) then
            SE.graphics.setColor(1, 1, 0.3, 0.9)
            SE.graphics.rectangle("line", x - 1, y - 1, w + 2, h + 2)
        end
    end
    SE.graphics.setColor(1, 1, 1, 1)
end

local function drawSelection()
    local obj = inspector.selected
    if (not obj) then return end

    local l, t, r, b = objectBounds(obj)
    SE.graphics.setColor(COL_SEL[1], COL_SEL[2], COL_SEL[3], 1)
    SE.graphics.setLineWidth(1)
    SE.graphics.rectangle("line", math.floor(l), math.floor(t), math.floor(r - l), math.floor(b - t))
    SE.graphics.setColor(1, 1, 1, 1)

    local fp = obj._four_point
    if (fp and fp.enabled) then
        local p1, p2, p3, p4 = fp.p1, fp.p2, fp.p3, fp.p4
        if (p1 and p2 and p3 and p4) then
            SE.graphics.setColor(0.5, 0.5, 1, 0.6)
            SE.graphics.line(p1[1], p1[2], p2[1], p2[2])
            SE.graphics.line(p2[1], p2[2], p4[1], p4[2])
            SE.graphics.line(p4[1], p4[2], p3[1], p3[2])
            SE.graphics.line(p3[1], p3[2], p1[1], p1[2])
        end

        for i, name in ipairs(CORNER_NAMES) do
            local point = fp[name]
            if (point) then
                SE.graphics.setColor(CORNER_COLORS[i][1], CORNER_COLORS[i][2], CORNER_COLORS[i][3], 0.9)
                SE.graphics.circle("fill", point[1], point[2], HANDLE_RADIUS)
                SE.graphics.setColor(1, 1, 1, 0.9)
                SE.graphics.circle("line", point[1], point[2], HANDLE_RADIUS)
            end
        end
        SE.graphics.setColor(1, 1, 1, 1)
    end

    local stripLeft = inspector.hideUi and 4 or (LEFT.x + LEFT.w + 4)
    local stripRight = inspector.hideUi and (CANVAS_WIDTH - 4) or (RIGHT.x - 4)
    local tag = fitText(basename(obj.path) .. "  #" .. tostring(obj._id), stripRight - stripLeft)
    local tagWidth = font():getWidth(tag) + 6
    local tagX = clamp(l, stripLeft, math.max(stripLeft, stripRight - tagWidth))
    drawPlate(tag, tagX, math.max(2, t - FONT_SIZE - 6), COL_SEL)
end

local function drawStatus()
    local hint = "F3 exit    F9 panels    click select    drag move    wheel scroll    R rescan"
    if (inspector.hideUi) then
        hint = "F3 exit    F9 = show panels"
    end

    if (inspector.message and inspector.messageTime > 0) then
        drawPlate(inspector.message, 6, 464, COL_WARN)
    else
        drawPlate(hint, 6, 464, COL_DIM)
    end

    if (Scenes.current and Scenes.current.pausing) then
        drawPlate("PAUSED", CANVAS_WIDTH - 14 - font():getWidth("PAUSED"), 464, COL_WARN)
    end
end

function inspector.Update(dt)
    if (not inspector.active) then return end

    if (Scenes.current ~= inspector.scene) then
        closeInspector()
        return
    end

    inspector.clock = inspector.clock + (dt or 0)
    if (inspector.clock - inspector.lastScan >= SCAN_INTERVAL) then
        inspector.lastScan = inspector.clock
        refreshCandidates()
    end

    if (inspector.messageTime > 0) then
        inspector.messageTime = inspector.messageTime - (dt or 0)
    end

    local sx, sy = SE.mouse.getPosition()
    inspector.mouse.x, inspector.mouse.y = GUI.Input.ScreenToCanvas(sx, sy)

    if (inspector.focus) then
        inspector.focus:Update(dt)
    end

    syncFields(inspector.selected)
    updateHover()
end

function inspector.Draw()
    if (not inspector.active) then return end

    if (not inspector.hideUi) then
        drawEntries()
        drawScrollBar()
        drawSwatches()
    end

    drawSelection()
    drawStatus()
end

function inspector.Toggle()
    toggleInspector()
end

function inspector.Open()
    openInspector()
end

function inspector.Close()
    closeInspector()
end

---@param key string
---@param isrepeat boolean|nil
---@return boolean consumed
function inspector.HandleKey(key, isrepeat)
    local ctrl = love.keyboard.isDown("lctrl") or love.keyboard.isDown("rctrl")
    if (not isrepeat and (key == "f3" or (key == "d" and ctrl))) then
        toggleInspector()
        return true
    end
    if (not inspector.active) then return false end

    if (key == "f9" and not isrepeat) then
        togglePanels()
        return true
    end

    if (key == "escape") then
        if (inspector.focus) then
            inspector.focus:Blur()
            inspector.focus = nil
            syncFields(inspector.selected)
        else
            closeInspector()
        end
        return true
    end

    local input = inspector.focus
    if (input) then
        if (key == "tab") then
            inspector.focus = nil
            input:Blur()
            syncFields(inspector.selected)
            return true
        end
        input:HandleKeyPressed(key)
        return true
    end

    if (key == "r" and not isrepeat) then
        refreshCandidates()
    end
    return true
end

---@param text string
---@return boolean consumed
function inspector.TextInput(text)
    local input = inspector.focus
    if (not input) then return false end
    input:HandleTextInput(text)
    return true
end

---@param sx number
---@param sy number
---@param button number|nil
---@return boolean consumed
function inspector.MousePressed(sx, sy, button)
    if (not inspector.active) then return false end

    local cx, cy = GUI.Input.ScreenToCanvas(sx, sy)
    inspector.mouse.x, inspector.mouse.y = cx, cy

    if (button == 1 and inspector.focus and not inspector.focus:ContainsPoint(cx, cy)) then
        inspector.focus:Blur()
        inspector.focus = nil
        syncFields(inspector.selected)
    end

    if (not inspector.hideUi and inside(cx, cy, LEFT)) then
        handleListPress(cx, cy)
        return true
    end
    if (not inspector.hideUi and inside(cx, cy, RIGHT)) then
        if (button == 1) then
            handlePanelPress(cx, cy)
        end
        return true
    end

    if (button == 1) then
        handleCanvasPress(cx, cy)
    end
    return true
end

---@return boolean consumed
function inspector.MouseReleased()
    if (not inspector.active) then return false end
    if (inspector.drag) then
        inspector.drag = nil
        syncFields(inspector.selected)
        refreshRows(inspector.selected)
    end
    return true
end

---@param sx number
---@param sy number
---@return boolean consumed
function inspector.MouseMoved(sx, sy)
    if (not inspector.active) then return false end
    local cx, cy = GUI.Input.ScreenToCanvas(sx, sy)
    inspector.mouse.x, inspector.mouse.y = cx, cy
    handleDrag(cx, cy)
    return true
end

---@param _ number
---@param y number
---@return boolean consumed
function inspector.WheelMoved(_, y)
    if (not inspector.active) then return false end
    if (inspector.hideUi) then return true end

    local mx, my = inspector.mouse.x, inspector.mouse.y
    if (inside(mx, my, LEFT)) then
        local maxScroll = math.max(0, #inspector.objects - ROW_COUNT)
        inspector.scroll = clamp(inspector.scroll - y, 0, maxScroll)
        refreshRows(inspector.selected)
    end
    return true
end

return inspector
