--- VirtualKeyboard.lua - mesh-rendered on-screen touch controller (8-way d-pad disc + round buttons, normalized layout). Draws in screen space; presses go through Keyboard/Joystick simulation.

---@class VirtualKeyboardModule
local VirtualKeyboard = {
    enabled = false,
    visible = true,
    autoDetect = true,
    target = "Keyboard",
    emitEvents = true,
    alpha = 0.42,
    deadzone = 0.28,
    grabScale = 1.25,
    hysteresis = math.rad(12),
    editMode = false,
    debug = false,

    controls = {},
    boundTouches = {},

    baseColor = { 0.08, 0.08, 0.12 },
    idleColor = { 0.20, 0.20, 0.27 },
    rimColor  = { 0.82, 0.85, 0.95 },
    iconColor = { 0.76, 0.79, 0.87 },
    textColor = { 1.00, 1.00, 1.00 },

    hitPadding = 1.08,
    savePath = "vk_layout.json",

    outlineColor = { 0.00, 0.00, 0.00 },
    outlineWidth = 2,

    engFont     = "Resources/Fonts/determination_mono.ttf",
    engSize     = 27,
    engScale    = 1,
    nonEngFont  = "Resources/Fonts/simsun.ttc",
    nonEngSize  = 13,
    nonEngScale = 2,

    useLocalize = true,
    l10nPrefix = "VirtualKeyboard.",

    menuOpen = false,
    menuPage = "root",
    keyPage = 0,
    keysPerPage = 24,
    keyColumns = 6,
    deleteMode = false,
    deleteTarget = nil,
    menuItems = {},
    menuRect = nil,
    editBar = nil,
    uiTouches = {},
    lang = nil,
    toastText = nil,
    toastUntil = 0,
    loadedLayout = false,
    userDisabled = false,
    frameX = 0,
    frameY = 0,
    frameW = 0,
    frameH = 0,
}

VirtualKeyboard.buttons = VirtualKeyboard.controls

local MOUSE_TOUCH_ID = "__vk_mouse"
local TWO_PI = math.pi * 2
local STEP = math.pi / 4
local QUARTER = math.pi / 2

local HUB = 0.26
local APOTHEM = math.cos(math.pi / 8)

local DIR_SCHEMES = {
    arrows = {
        [0] = { "right" },
        [1] = { "right", "down" },
        [2] = { "down" },
        [3] = { "left", "down" },
        [4] = { "left" },
        [5] = { "left", "up" },
        [6] = { "up" },
        [7] = { "up", "right" },
    },
    wasd = {
        [0] = { "d" },
        [1] = { "d", "s" },
        [2] = { "s" },
        [3] = { "a", "s" },
        [4] = { "a" },
        [5] = { "a", "w" },
        [6] = { "w" },
        [7] = { "w", "d" },
    },
}

--- Register (or replace) a custom 8-direction key set.
---@param name string
---@param list table array indexed 0..7 of key arrays
function VirtualKeyboard.SetScheme(name, list)
    if (type(name) ~= "string" or type(list) ~= "table") then return end
    DIR_SCHEMES[name] = list
end

--- Names of every registered scheme (for the "add d-pad" picker).
---@return table
function VirtualKeyboard.GetSchemes()
    local names = {}
    for name in pairs(DIR_SCHEMES) do names[#names + 1] = name end
    table.sort(names)
    return names
end

--- Keys a disc presses for a given sector (nil for "no direction").
---@param ctrl table
---@param dir string
local function dirKeys(ctrl, dir)
    if (not dir or dir < 0) then return nil end
    local set = DIR_SCHEMES[ctrl.scheme] or DIR_SCHEMES.arrows
    return set[dir]
end

--- Change which key set a disc uses ("arrows", "wasd", or a custom one).
---@param id string
---@param scheme string
---@return boolean
function VirtualKeyboard.SetDpadScheme(id, scheme)
    local ctrl = VirtualKeyboard.GetControl(id)
    if (ctrl and ctrl.kind == "dpad" and DIR_SCHEMES[scheme]) then
        ctrl.scheme = scheme
        return true
    end
    return false
end

local defaultLayout = {
    { id = "dpad",  kind = "dpad",   nx = 0.20, ny = 0.72, fr = 0.170, color = { 1.00, 1.00, 1.00 } },
    { id = "z",     kind = "button", nx = 0.88, ny = 0.84, fr = 0.075, key = "z", label = "Z", color = { 0.22, 0.52, 0.85 } },
    { id = "x",     kind = "button", nx = 0.72, ny = 0.84, fr = 0.075, key = "x", label = "X", color = { 0.78, 0.30, 0.32 } },
    { id = "c",     kind = "button", nx = 0.80, ny = 0.66, fr = 0.075, key = "c", label = "C", color = { 0.45, 0.34, 0.78 } },
    { id = "menu",  kind = "button", nx = 0.055, ny = 0.080, fr = 0.045, icon = "bars", fn = "menu",  color = { 0.35, 0.38, 0.46 } },
    { id = "edit",  kind = "button", nx = 0.140, ny = 0.080, fr = 0.042, icon = "move", fn = "layout", color = { 0.30, 0.44, 0.38 } },
    { id = "esc",   kind = "button", nx = 0.945, ny = 0.080, fr = 0.045, key = "escape", label = "ESC", color = { 0.58, 0.36, 0.34 } },
}

local keyChoices = {}
do
    local seen = {}
    local function addKey(k)
        if (not seen[k]) then seen[k] = true; keyChoices[#keyChoices + 1] = k end
    end
    for _, k in ipairs({
        "z", "x", "c", "up", "down", "left", "right",
        "confirm", "cancel", "menu", "shift", "ctrl", "alt",
        "space", "return", "escape", "tab", "backspace",
    }) do addKey(k) end
    for i = 97, 122 do addKey(string.char(i)) end
    for i = 48, 57 do addKey(string.char(i)) end
    for i = 1, 12 do addKey("f" .. i) end
    for _, k in ipairs({
        "lshift", "rshift", "lctrl", "rctrl", "lalt", "ralt",
        "capslock", "numlock", "scrolllock", "insert", "delete",
        "home", "end", "pageup", "pagedown", "printscreen", "pause",
        "mouse1", "mouse2", "mouse3", "mouse4", "mouse5",
        "-", "=", "[", "]", "\\", ";", "'", ",", ".", "/", "`",
    }) do addKey(k) end
    for i = 0, 9 do addKey("kp" .. i) end
end

local function isProtectedControl(ctrl)
    return ctrl ~= nil and (ctrl.fn == "menu" or ctrl.fn == "layout")
end

local function clamp(v, lo, hi)
    if (v < lo) then return lo end
    if (v > hi) then return hi end
    return v
end

local function getFrame()
    local fw = VirtualKeyboard.frameW or VirtualKeyboard.screenW or (SE.graphics and SE.graphics.getWidth()) or 1
    local fh = VirtualKeyboard.frameH or VirtualKeyboard.screenH or (SE.graphics and SE.graphics.getHeight()) or 1
    return VirtualKeyboard.frameX or 0, VirtualKeyboard.frameY or 0, fw, fh
end

local function clampToBounds(nx, ny, fr)
    local _, _, fw, fh = getFrame()
    local unit = math.min(fw, fh)
    local r = (fr or 0.07) * unit
    local hx = math.min(0.5, r / fw)
    local hy = math.min(0.5, r / fh)
    return clamp(nx, hx, 1 - hx), clamp(ny, hy, 1 - hy)
end

local function findFreeSpot(fr, startNx, startNy)
    local fx, fy, fw, fh = getFrame()
    local unit = math.min(fw, fh)
    local rNew = fr * unit
    local spots = {
        { startNx, startNy }, { 0.5, 0.42 }, { 0.5, 0.58 }, { 0.36, 0.5 }, { 0.64, 0.5 },
        { 0.5, 0.30 }, { 0.5, 0.70 }, { 0.36, 0.34 }, { 0.64, 0.34 },
        { 0.36, 0.66 }, { 0.64, 0.66 }, { 0.24, 0.36 }, { 0.76, 0.36 },
        { 0.24, 0.64 }, { 0.76, 0.64 }, { 0.5, 0.18 }, { 0.5, 0.82 },
    }
    for _, p in ipairs(spots) do
        local nx, ny = clampToBounds(p[1], p[2], fr)
        local cx, cy = fx + nx * fw, fy + ny * fh
        local free = true
        for _, c in ipairs(VirtualKeyboard.controls) do
            local dx = cx - (fx + (c.nx or 0.5) * fw)
            local dy = cy - (fy + (c.ny or 0.5) * fh)
            local rr = rNew + (c.fr or 0.07) * unit + 0.012 * unit
            if (dx * dx + dy * dy < rr * rr) then
                free = false
                break
            end
        end
        if (free) then return nx, ny end
    end
    local n = #VirtualKeyboard.controls
    return clampToBounds(startNx + 0.035 * ((n % 3) - 1), startNy + 0.04 * ((math.floor(n / 3) % 3) - 1), fr)
end

local function alphaOf(ctrl)
    return ctrl.alpha or VirtualKeyboard.alpha or 0.5
end

local function setColor(c, a)
    SE.graphics.setColor(c[1], c[2], c[3], clamp(a, 0, 1))
end

local function mixColor(a, b, t)
    return {
        a[1] + (b[1] - a[1]) * t,
        a[2] + (b[2] - a[2]) * t,
        a[3] + (b[3] - a[3]) * t,
    }
end

local LABEL_SETS = {
    en = {
        title = "VIRTUAL PAD", add_button = "Add button", add_dpad = "Add d-pad",
        delete = "Delete a control", edit = "Edit layout", import = "Import",
        export = "Export", reset = "Reset layout", close = "Close", back = "Back",
        pick_key = "Pick a key to map", pick_scheme = "Pick a direction scheme",
        delete_hint = "Tap a control to delete it",
        exported = "Exported", imported = "Imported", deleted = "Deleted", added = "Added",
        no_json = "JSON library missing", export_failed = "Export failed",
        import_failed = "Import failed", failed = "Failed",
        done = "Done", edit_hint = "Drag controls to move. Tap DONE to finish.",
        delete_confirm_hint = "Tap it again to delete",
        reset_confirm = "Reset layout?", reset_done = "Layout reset",
    },
    zh = {
        title = "虚拟按键", add_button = "添加按钮", add_dpad = "添加方向盘",
        delete = "删除按键", edit = "编辑布局", import = "导入布局",
        export = "导出布局", reset = "重置布局", close = "关闭", back = "返回",
        pick_key = "选择要映射的按键", pick_scheme = "选择方向键映射方案",
        delete_hint = "点按要删除的控件",
        exported = "已导出", imported = "已导入", deleted = "已删除", added = "已添加",
        no_json = "缺少 JSON 库", export_failed = "导出失败",
        import_failed = "导入失败", failed = "操作失败",
        done = "完成", edit_hint = "拖动按键调整位置，点“完成”结束",
        delete_confirm_hint = "再点一次要删除的控件",
        reset_confirm = "确定重置布局？", reset_done = "已重置布局",
    },
}

local localizeRef
local function currentLocalize()
    if (localizeRef) then return localizeRef end
    local l = rawget(_G, "Localize")
    if (type(l) == "table" and l.localizeText) then localizeRef = l end
    return localizeRef
end

--- Which built-in wording table to use. An explicit SetLanguage() wins;
--- otherwise the language follows the one Localize has loaded.
---@return string
local function resolveLanguage()
    if (VirtualKeyboard.lang) then return VirtualKeyboard.lang end
    local l = currentLocalize()
    local code = l and tostring(l.currentLanguage or "")
    if (code and code:sub(1, 2):lower() == "zh") then return "zh" end
    return "en"
end

local labelCache = {}
local labelCacheLang

--- Drop the cached Localize lookups (call after a runtime language switch).
function VirtualKeyboard.ClearLabelCache()
    labelCache = {}
    labelCacheLang = nil
end

--- Look up a menu / editor string.
---@param key string
---@return string
function VirtualKeyboard.L(key)
    if (VirtualKeyboard.useLocalize and not VirtualKeyboard.lang) then
        local l = currentLocalize()
        if (l) then
            local lang = tostring(l.currentLanguage or "")
            if (lang ~= labelCacheLang) then
                labelCache, labelCacheLang = {}, lang
            end
            local cached = labelCache[key]
            if (cached == nil) then
                local full = VirtualKeyboard.l10nPrefix .. key
                local ok, value = pcall(l.localizeText, full)
                cached = (ok and type(value) == "string" and value ~= "") and value or false
                if (cached) then labelCache[key] = cached end
            end
            if (cached) then return cached end
        end
    end
    local set = LABEL_SETS[resolveLanguage()] or LABEL_SETS.en
    return set[key] or LABEL_SETS.en[key] or key
end

--- Force a label language: "zh", "en", or a full custom table.
function VirtualKeyboard.SetLanguage(which)
    if (type(which) == "table") then
        LABEL_SETS.custom = which
        VirtualKeyboard.lang = "custom"
    elseif (LABEL_SETS[which]) then
        VirtualKeyboard.lang = which
    end
end

--- Show a short lived message near the top of the screen.
---@param key string
local function toast(key)
    VirtualKeyboard.toastText = VirtualKeyboard.L(key)
    local now = (SE.timer and SE.timer.getTime) and SE.timer.getTime() or 0
    VirtualKeyboard.toastUntil = now + 1.8
end

local eventQueue = {}
local eventPending = {}
local flushing = false

--- Can this name be delivered as a real key event? Bind names and mouse
--- buttons only exist inside the engine, so they stay state-only.
---@param key table
---@return boolean
local function isEventKey(key)
    if (type(key) ~= "string" or key == "") then return false end
    if (key:sub(1, 5):lower() == "mouse") then return false end
    local binds = Keyboard and Keyboard.binds
    if (binds and (binds[key] or binds[key:lower()])) then return false end
    return true
end

local function dispatchEvent(e)
    local scenes = rawget(_G, "Scenes")
    if (type(scenes) == "table" and scenes.current) then
        local scene = scenes.current
        local handler = scene[e.kind]
        if (type(handler) == "function" and not (e.kind == "keypressed" and scene.pausing)) then
            handler(e.key, e.key, false)
        end
        return
    end
    local fn = love and love[e.kind]
    if (type(fn) == "function") then
        fn(e.key, e.key, false)
    end
end

local function flushEvents()
    if (flushing or #eventQueue == 0) then return end
    flushing = true
    local events = eventQueue
    eventQueue = {}
    for _, e in ipairs(events) do
        dispatchEvent(e)
    end
    flushing = false
end

local function pressKey(key)
    if (not key) then return end
    if (VirtualKeyboard.target == "Joystick") then
        if (Joystick and Joystick.SimulatePress) then Joystick.SimulatePress(key) end
    else
        if (Keyboard and Keyboard.SimulatePress) then Keyboard.SimulatePress(key) end
        if (VirtualKeyboard.emitEvents and isEventKey(key) and not eventPending[key]) then
            eventPending[key] = true
            eventQueue[#eventQueue + 1] = { kind = "keypressed", key = key }
        end
    end
end

local function releaseKey(key)
    if (not key) then return end
    if (VirtualKeyboard.target == "Joystick") then
        if (Joystick and Joystick.SimulateRelease) then Joystick.SimulateRelease(key) end
    else
        if (Keyboard and Keyboard.SimulateRelease) then Keyboard.SimulateRelease(key) end
        if (eventPending[key]) then
            eventPending[key] = nil
            eventQueue[#eventQueue + 1] = { kind = "keyreleased", key = key }
        end
    end
end

--- Press exactly `keys`, releasing whatever is no longer wanted. Shared keys
--- stay held, so the character never stutters when the finger crosses a sector.
---@param ctrl table
---@param keys table
local function applyKeys(ctrl, keys)
    local wanted = {}
    if (keys) then
        for _, k in ipairs(keys) do wanted[k] = true end
    end
    for k in pairs(ctrl.held) do
        if (not wanted[k]) then
            releaseKey(k)
            ctrl.held[k] = nil
        end
    end
    for k in pairs(wanted) do
        if (not ctrl.held[k]) then
            pressKey(k)
            ctrl.held[k] = true
        end
    end
end

local function makeControl(def)
    local ctrl = {
        id = def.id,
        kind = def.kind or "button",
        key = def.key,
        label = def.label,
        icon = def.icon,
        fn = def.fn,
        scheme = def.scheme,
        nx = def.nx or 0.5,
        ny = def.ny or 0.5,
        fr = def.fr or 0.07,
        color = def.color or { 0.35, 0.35, 0.45 },
        alpha = def.alpha,
        outlineWidth = def.outlineWidth,
        outlineColor = def.outlineColor,
        enabled = def.enabled ~= false,
        held = {},
        pressed = false,
        dir = -1,
        boundBy = nil,
        cx = 0, cy = 0, r = 1,
        x = 0, y = 0, w = 0, h = 0,
    }
    return ctrl
end

local function buildDefaultControls()
    VirtualKeyboard.controls = {}
    for _, def in ipairs(defaultLayout) do
        table.insert(VirtualKeyboard.controls, makeControl(def))
    end
    VirtualKeyboard.buttons = VirtualKeyboard.controls
end

--- Keep the menu key and the layout key present; an imported layout must not be
--- able to remove the only way to reach the editor.
local ensureUniqueId

--- Keep the menu key and the layout key present; an imported layout must not be
--- able to remove the only way to reach the editor.
local function ensureSystemControls()
    local hasMenu, hasEdit = false, false
    for _, c in ipairs(VirtualKeyboard.controls) do
        if (c.fn == "menu") then hasMenu = true end
        if (c.fn == "layout") then hasEdit = true end
    end
    for _, def in ipairs(defaultLayout) do
        if (def.fn == "menu" and not hasMenu) then
            table.insert(VirtualKeyboard.controls, ensureUniqueId(makeControl(def)))
            hasMenu = true
        elseif (def.fn == "layout" and not hasEdit) then
            table.insert(VirtualKeyboard.controls, ensureUniqueId(makeControl(def)))
            hasEdit = true
        end
    end
end

local LAYOUT_VERSION = 2

--- Re-add any default control an older save is missing (positions of the rest
--- are kept).
local function mergeNewDefaults()
    local have = {}
    for _, c in ipairs(VirtualKeyboard.controls) do have[c.id] = true end
    for _, def in ipairs(defaultLayout) do
        if (not have[def.id]) then
            table.insert(VirtualKeyboard.controls, makeControl(def))
        end
    end
end

--- Give a freshly added control an id that does not collide with an existing one.
---@param ctrl table
---@return table
ensureUniqueId = function(ctrl)
    local base = ctrl.id or "ctrl"
    local id, n = base, 1
    while (VirtualKeyboard.GetControl(id)) do
        n = n + 1
        id = base .. "_" .. n
    end
    ctrl.id = id
    return ctrl
end

local KEY_COLORS = {
    z = { 0.22, 0.52, 0.85 }, x = { 0.78, 0.30, 0.32 }, c = { 0.45, 0.34, 0.78 },
    confirm = { 0.22, 0.62, 0.45 }, cancel = { 0.82, 0.52, 0.22 }, menu = { 0.35, 0.38, 0.46 },
    shift = { 0.40, 0.62, 0.62 }, up = { 0.30, 0.55, 0.70 }, down = { 0.30, 0.55, 0.70 },
    left = { 0.30, 0.55, 0.70 }, right = { 0.30, 0.55, 0.70 },
    f2 = { 0.34, 0.44, 0.58 }, escape = { 0.58, 0.36, 0.34 },
}

--- Append a control to the current layout and rebuild the geometry.
---@param def table
---@return table
function VirtualKeyboard.AddControl(def)
    local ctrl = ensureUniqueId(makeControl(def))
    table.insert(VirtualKeyboard.controls, ctrl)
    VirtualKeyboard.Layout()
    return ctrl
end

--- Remove a control by id (menu / layout keys are protected).
---@param id string
---@return boolean
--- Remove a control by id (menu / layout keys are protected by function).
---@param id string
---@return boolean
function VirtualKeyboard.RemoveControl(id)
    for i, c in ipairs(VirtualKeyboard.controls) do
        if (c.id == id) then
            if (isProtectedControl(c)) then return false end
            applyKeys(c, nil)
            c.pressed = false
            c.dir = -1
            c.boundBy = nil
            table.remove(VirtualKeyboard.controls, i)
            if (VirtualKeyboard.deleteTarget == c) then VirtualKeyboard.deleteTarget = nil end
            VirtualKeyboard.Layout()
            return true
        end
    end
    return false
end

--- Add a round button mapped to `key`, then drop into edit mode to place it.
---@param key string
---@return table
function VirtualKeyboard.AddKeyButton(key)
    local nx, ny = findFreeSpot(0.075, 0.5, 0.42)
    local ctrl = VirtualKeyboard.AddControl({
        id = "btn_" .. tostring(key),
        kind = "button",
        key = key,
        label = tostring(key):upper(),
        nx = nx, ny = ny, fr = 0.075,
        color = KEY_COLORS[key] or { 0.35, 0.45, 0.55 },
    })
    VirtualKeyboard.SetMenuOpen(false)
    VirtualKeyboard.SetEditMode(true)
    VirtualKeyboard.SaveLayout()
    toast("added")
    return ctrl
end

--- Add another 8-way disc.
---@param scheme string|nil "arrows" (default) | "wasd" | a custom scheme
---@return table
function VirtualKeyboard.AddDpad(scheme)
    local nx, ny = findFreeSpot(0.15, 0.30, 0.55)
    local ctrl = VirtualKeyboard.AddControl({
        id = "dpad", kind = "dpad", nx = nx, ny = ny, fr = 0.15,
        scheme = DIR_SCHEMES[scheme] and scheme or "arrows",
        color = { 1.00, 1.00, 1.00 },
    })
    VirtualKeyboard.SetMenuOpen(false)
    VirtualKeyboard.SetEditMode(true)
    VirtualKeyboard.SaveLayout()
    toast("added")
    return ctrl
end

function VirtualKeyboard.GetControl(id)
    for _, ctrl in ipairs(VirtualKeyboard.controls) do
        if (ctrl.id == id) then return ctrl end
    end
    return nil
end

--- Replace the whole layout. Each def: { id, kind, key, label, icon, fn,
--- nx, ny, fr, color, alpha, enabled }.
---@param layout table|nil
function VirtualKeyboard.SetLayout(layout)
    if (not layout) then layout = defaultLayout end
    VirtualKeyboard.controls = {}
    VirtualKeyboard.buttons = VirtualKeyboard.controls
    for _, def in ipairs(layout) do
        table.insert(VirtualKeyboard.controls, makeControl(def))
    end
    VirtualKeyboard.Layout()
end

--- Append one control to the current layout (unique id, geometry refreshed).
---@param def table
---@return table
function VirtualKeyboard.AddButton(def)
    return VirtualKeyboard.AddControl(def)
end

function VirtualKeyboard.SetButtonEnabled(id, bool)
    local ctrl = VirtualKeyboard.GetControl(id)
    if (ctrl) then ctrl.enabled = not not bool end
end

--- Move a control (normalized centre).
---@param id string
---@param nx number
---@param ny number
function VirtualKeyboard.SetControlPos(id, nx, ny)
    local ctrl = VirtualKeyboard.GetControl(id)
    if (not ctrl) then return end
    ctrl.nx, ctrl.ny = clampToBounds(nx or ctrl.nx, ny or ctrl.ny, ctrl.fr)
end

--- Resize a control (radius as a fraction of min(w, h)).
---@param id string
---@param fr number
function VirtualKeyboard.SetControlSize(id, fr)
    local ctrl = VirtualKeyboard.GetControl(id)
    if (not ctrl or type(fr) ~= "number") then return end
    ctrl.fr = clamp(fr, 0.03, 0.35)
    ctrl.nx, ctrl.ny = clampToBounds(ctrl.nx, ctrl.ny, ctrl.fr)
end

--- Per-control opacity (nil = follow the global alpha).
---@param id string
---@param a number
function VirtualKeyboard.SetControlAlpha(id, a)
    local ctrl = VirtualKeyboard.GetControl(id)
    if (ctrl) then ctrl.alpha = a end
end

--- Restore the factory layout and drop the saved one.
function VirtualKeyboard.ResetLayout()
    buildDefaultControls()
    VirtualKeyboard.Layout()
    if (SE.filesystem and SE.filesystem.remove) then
        pcall(SE.filesystem.remove, VirtualKeyboard.savePath)
    end
end

local jsonLibCache
local function jsonLib()
    if (jsonLibCache ~= nil) then return jsonLibCache or nil end
    jsonLibCache = false
    if (type(ImportFile) == "function") then
        local ok, lib = pcall(ImportFile, "Utils.SafeJson")
        if (ok and type(lib) == "table" and lib.encode and lib.parse) then
            jsonLibCache = lib
        end
    end
    return jsonLibCache or nil
end

--- Serialize the current layout to a plain table (ready to be JSON encoded).
function VirtualKeyboard.GetLayoutTable()
    local controls = {}
    for _, c in ipairs(VirtualKeyboard.controls) do
        controls[#controls + 1] = {
            id = c.id,
            kind = c.kind,
            key = c.key,
            label = c.label,
            icon = c.icon,
            fn = c.fn,
            scheme = c.scheme,
            nx = c.nx,
            ny = c.ny,
            fr = c.fr,
            alpha = c.alpha,
            outlineWidth = c.outlineWidth,
            outlineColor = c.outlineColor,
            color = c.color,
            enabled = c.enabled,
        }
    end
    return { format = "soulengine.vklayout", version = LAYOUT_VERSION, controls = controls }
end

local function validColor(value, fallback)
    if (type(value) == "table" and type(value[1]) == "number"
        and type(value[2]) == "number" and type(value[3]) == "number") then
        return {
            clamp(value[1], 0, 1), clamp(value[2], 0, 1), clamp(value[3], 0, 1),
        }
    end
    if (fallback) then return { fallback[1], fallback[2], fallback[3] } end
    return nil
end

local function numberInRange(value, fallback, lo, hi)
    local v = tonumber(value)
    if (not v) then return fallback end
    return clamp(v, lo, hi)
end

local function sanitizeDef(entry)
    local def = {
        id = entry.id,
        kind = (entry.kind == "dpad") and "dpad" or "button",
        key = (type(entry.key) == "string") and entry.key or nil,
        label = (type(entry.label) == "string") and entry.label or nil,
        icon = (type(entry.icon) == "string") and entry.icon or nil,
        fn = (type(entry.fn) == "string") and entry.fn or nil,
        scheme = (type(entry.scheme) == "string") and entry.scheme or nil,
        nx = numberInRange(entry.nx, 0.5, 0, 1),
        ny = numberInRange(entry.ny, 0.5, 0, 1),
        fr = numberInRange(entry.fr, 0.07, 0.02, 0.5),
        color = validColor(entry.color, { 0.35, 0.35, 0.45 }),
        alpha = (tonumber(entry.alpha) ~= nil) and clamp(tonumber(entry.alpha), 0, 1) or nil,
        outlineWidth = (tonumber(entry.outlineWidth) ~= nil)
            and clamp(tonumber(entry.outlineWidth), 0, 64) or nil,
        outlineColor = validColor(entry.outlineColor, nil),
        enabled = entry.enabled ~= false,
    }
    return def
end

--- Apply a layout table (inverse of GetLayoutTable): invalid entries are
--- sanitized, duplicate ids are renamed and system keys are restored.
---@param data table
---@return boolean
function VirtualKeyboard.ApplyLayoutTable(data)
    if (type(data) ~= "table" or type(data.controls) ~= "table") then return false end
    local controls = {}
    local used = {}
    for _, entry in ipairs(data.controls) do
        if (type(entry) == "table" and type(entry.id) == "string" and entry.id ~= "") then
            local def = sanitizeDef(entry)
            local id, n = def.id, 1
            while (used[id]) do
                n = n + 1
                id = def.id .. "_" .. n
            end
            def.id = id
            used[id] = true
            controls[#controls + 1] = makeControl(def)
        end
    end
    if (#controls == 0) then return false end
    VirtualKeyboard.controls = controls
    VirtualKeyboard.buttons = controls
    ensureSystemControls()
    if ((tonumber(data.version) or 1) < LAYOUT_VERSION) then mergeNewDefaults() end
    VirtualKeyboard.Layout()
    return true
end

function VirtualKeyboard.SaveLayout()
    if (not (SE.filesystem and SE.filesystem.write)) then return false end
    local lib = jsonLib()
    if (not lib) then return false end
    local ok, text = pcall(lib.encode, VirtualKeyboard.GetLayoutTable())
    if (not ok or type(text) ~= "string") then return false end
    return pcall(SE.filesystem.write, VirtualKeyboard.savePath, text)
end

function VirtualKeyboard.LoadLayout()
    if (not (SE.filesystem and SE.filesystem.read and SE.filesystem.getInfo)) then return false end
    if (not SE.filesystem.getInfo(VirtualKeyboard.savePath)) then return false end
    local lib = jsonLib()
    if (not lib) then return false end
    local text = SE.filesystem.read(VirtualKeyboard.savePath)
    if (type(text) ~= "string") then return false end
    local ok, data = pcall(lib.parse, text)
    if (not ok or type(data) ~= "table") then return false end
    if (not VirtualKeyboard.ApplyLayoutTable(data)) then return false end
    return true
end

--- Write the layout as JSON into the save directory and to the clipboard when
--- available so it can be copied off the device.
---@return boolean
function VirtualKeyboard.ExportLayout()
    local lib = jsonLib()
    if (not lib) then toast("no_json"); return false end
    local ok, text = pcall(lib.encode, VirtualKeyboard.GetLayoutTable())
    if (not ok or type(text) ~= "string") then toast("export_failed"); return false end
    local written, copied = false, false
    if (SE.filesystem and SE.filesystem.write) then
        written = pcall(SE.filesystem.write, VirtualKeyboard.savePath, text)
    end
    if (SE.system and SE.system.setClipboardText) then
        copied = pcall(SE.system.setClipboardText, text)
    end
    local success = written or copied
    toast(success and "exported" or "export_failed")
    return success
end

local function trimmedJSON(text)
    if (type(text) ~= "string") then return nil end
    local trimmed = text:match("^%s*(.-)%s*$")
    if (trimmed and trimmed:sub(1, 1) == "{") then return trimmed end
    return nil
end

--- Import a layout. By default the clipboard JSON wins over the saved file;
--- `source` can force "clipboard" or "file".
---@param source string|nil
---@return boolean
function VirtualKeyboard.ImportLayout(source)
    local lib = jsonLib()
    if (not lib) then toast("no_json"); return false end
    local function applyText(text)
        if (type(text) ~= "string") then return false end
        local ok, data = pcall(lib.parse, text)
        if (not ok or type(data) ~= "table") then return false end
        return VirtualKeyboard.ApplyLayoutTable(data)
    end
    local function applyClipboard()
        if (not (SE.system and SE.system.getClipboardText)) then return false end
        local ok, clip = pcall(SE.system.getClipboardText)
        local text = ok and trimmedJSON(clip) or nil
        if (not text) then return false end
        return applyText(text)
    end
    local function applyFile()
        if (not (SE.filesystem and SE.filesystem.getInfo and SE.filesystem.read)) then return false end
        if (not SE.filesystem.getInfo(VirtualKeyboard.savePath)) then return false end
        return applyText(SE.filesystem.read(VirtualKeyboard.savePath))
    end
    local ok = false
    if (source == "clipboard") then
        ok = applyClipboard()
    elseif (source == "file") then
        ok = applyFile()
    elseif (applyClipboard()) then
        ok = true
    elseif (not applyFile()) then
        ok = false
    else
        ok = true
    end
    if (not ok) then toast("import_failed"); return false end
    VirtualKeyboard.SaveLayout()
    toast("imported")
    return true
end

--- Open / close the menu. Opening also leaves delete mode and releases input.
function VirtualKeyboard.SetMenuOpen(bool)
    bool = not not bool
    if (bool == VirtualKeyboard.menuOpen) then return end
    VirtualKeyboard.menuOpen = bool
    if (bool) then
        VirtualKeyboard.deleteMode = false
        VirtualKeyboard.deleteTarget = nil
        VirtualKeyboard.menuPage = "root"
        VirtualKeyboard.ReleaseAll()
        VirtualKeyboard.ClearLabelCache()
    end
    VirtualKeyboard.MenuLayout()
end

local function startDeleteMode()
    VirtualKeyboard.deleteMode = true
    VirtualKeyboard.deleteTarget = nil
    VirtualKeyboard.SetMenuOpen(false)
end

local SCHEME_HINTS = {
    arrows = "up down left right",
    wasd = "W A S D",
}

local function openPage(page)
    VirtualKeyboard.menuPage = page
    VirtualKeyboard.keyPage = 0
    VirtualKeyboard.MenuLayout()
end

local rootActions = {
    { id = "add_button", label = "add_button", act = function() openPage("addkey") end },
    { id = "add_dpad", label = "add_dpad", act = function() openPage("addpad") end },
    { id = "delete", label = "delete", act = startDeleteMode },
    { id = "edit", label = "edit", act = function()
        VirtualKeyboard.SetEditMode(not VirtualKeyboard.editMode)
        VirtualKeyboard.SetMenuOpen(false)
    end },
    { id = "import", label = "import", act = function() VirtualKeyboard.SetMenuOpen(false); VirtualKeyboard.ImportLayout() end },
    { id = "export", label = "export", act = function() VirtualKeyboard.SetMenuOpen(false); VirtualKeyboard.ExportLayout() end },
    { id = "reset", label = "reset", danger = true, act = function() openPage("confirm_reset") end },
    { id = "close", label = "close", act = function() VirtualKeyboard.SetMenuOpen(false) end },
}

local function buildMenuItems()
    local items = {}
    local page = VirtualKeyboard.menuPage

    if (page == "addpad") then
        local names = VirtualKeyboard.GetSchemes()
        for i, name in ipairs(names) do
            items[i] = {
                id = "scheme:" .. name,
                label = name,
                hint = SCHEME_HINTS[name],
                raw = true,
                act = function() VirtualKeyboard.AddDpad(name) end,
            }
        end
        items[#items + 1] = { id = "back", label = "back", navRow = true, act = function() openPage("root") end }

    elseif (page == "addkey") then
        local perPage = VirtualKeyboard.keysPerPage
        local first = VirtualKeyboard.keyPage * perPage + 1
        local last = math.min(#keyChoices, first + perPage - 1)
        for i = first, last do
            local key = keyChoices[i]
            items[#items + 1] = {
                id = "key:" .. key,
                label = key,
                raw = true,
                act = function() VirtualKeyboard.AddKeyButton(key) end,
            }
        end
        items[#items + 1] = { id = "keyprev", label = "<", raw = true, navRow = true,
            disabled = VirtualKeyboard.keyPage <= 0,
            act = function()
                if (VirtualKeyboard.keyPage > 0) then
                    VirtualKeyboard.keyPage = VirtualKeyboard.keyPage - 1
                    VirtualKeyboard.MenuLayout()
                end
            end }
        items[#items + 1] = { id = "keynext", label = ">", raw = true, navRow = true,
            disabled = last >= #keyChoices,
            act = function()
                if (last < #keyChoices) then
                    VirtualKeyboard.keyPage = VirtualKeyboard.keyPage + 1
                    VirtualKeyboard.MenuLayout()
                end
            end }
        items[#items + 1] = { id = "back", label = "back", navRow = true, act = function() openPage("root") end }

    elseif (page == "confirm_reset") then
        items[#items + 1] = { id = "confirm_reset", label = "reset", danger = true, act = function()
            VirtualKeyboard.ResetLayout()
            VirtualKeyboard.SetMenuOpen(false)
            toast("reset_done")
        end }
        items[#items + 1] = { id = "back", label = "back", act = function() openPage("root") end }

    else
        for i, a in ipairs(rootActions) do items[i] = a end
    end
    return items
end

--- Recompute the menu panel and every row rectangle (screen space).
function VirtualKeyboard.MenuLayout()
    local w = VirtualKeyboard.screenW or (SE.graphics and SE.graphics.getWidth() or 0)
    local h = VirtualKeyboard.screenH or (SE.graphics and SE.graphics.getHeight() or 0)
    local unit = math.min(w, h)
    if (unit <= 0) then return end

    local items = buildMenuItems()
    VirtualKeyboard.menuItems = items

    local page = VirtualKeyboard.menuPage
    local cols = 2
    if (page == "addkey") then cols = VirtualKeyboard.keyColumns end
    local grid, nav = {}, {}
    for _, item in ipairs(items) do
        if (item.navRow) then nav[#nav + 1] = item else grid[#grid + 1] = item end
    end
    local gridRows = math.ceil(#grid / cols)
    local rows = gridRows + (#nav > 0 and 1 or 0)
    local pad = unit * 0.028
    local rowH = unit * 0.105
    local titleH = rowH * 0.9
    local mw = math.min(w * 0.92, unit * 1.30)
    local mh = titleH + rows * rowH + pad * 2
    local mx = (w - mw) * 0.5
    local my = (h - mh) * 0.5

    VirtualKeyboard.menuRect = { x = mx, y = my, w = mw, h = mh }
    local innerW = mw - pad * 2
    for i, item in ipairs(grid) do
        local c = (i - 1) % cols
        local r = math.floor((i - 1) / cols)
        item.x = mx + pad + c * (innerW / cols)
        item.y = my + pad + titleH + r * rowH
        item.w = innerW / cols
        item.h = rowH
    end
    if (#nav > 0) then
        local navW = innerW / #nav
        local navY = my + pad + titleH + gridRows * rowH
        for i, item in ipairs(nav) do
            item.x = mx + pad + (i - 1) * navW
            item.y = navY
            item.w = navW
            item.h = rowH
        end
    end
end

local function menuHit(x, y)
    for _, item in ipairs(VirtualKeyboard.menuItems) do
        if (item.x and x >= item.x and x <= item.x + item.w
            and y >= item.y and y <= item.y + item.h) then
            return item
        end
    end
    return nil
end

local function inMenuPanel(x, y)
    local r = VirtualKeyboard.menuRect
    return (r ~= nil and x >= r.x and x <= r.x + r.w and y >= r.y and y <= r.y + r.h)
end

local MESH = {}
local fontCache = {}

local function pushVertex(verts, x, y)
    verts[#verts + 1] = { x, y, 0, 0, 1, 1, 1, 1 }
end

local function pushTri(verts, ax, ay, bx, by, cx, cy)
    pushVertex(verts, ax, ay)
    pushVertex(verts, bx, by)
    pushVertex(verts, cx, cy)
end

local function buildCircleMesh(segments)
    local verts = {}
    pushVertex(verts, 0, 0)
    for i = 0, segments do
        local a = (i / segments) * TWO_PI
        pushVertex(verts, math.cos(a), math.sin(a))
    end
    return SE.graphics.newMesh(verts, "fan")
end

--- Band (annulus, or an annular sector) between two radii and two angles.
---@param r0 number
---@param r1 number
---@param a0 number
---@param a1 number
---@param segments number
local function buildBandMesh(r0, r1, a0, a1, segments)
    local verts = {}
    for i = 0, segments - 1 do
        local t0, t1 = i / segments, (i + 1) / segments
        local ang0, ang1 = a0 + (a1 - a0) * t0, a0 + (a1 - a0) * t1
        local c0, s0 = math.cos(ang0), math.sin(ang0)
        local c1, s1 = math.cos(ang1), math.sin(ang1)
        pushTri(verts, r1 * c0, r1 * s0, r0 * c0, r0 * s0, r0 * c1, r0 * s1)
        pushTri(verts, r1 * c0, r1 * s0, r0 * c1, r0 * s1, r1 * c1, r1 * s1)
    end
    return SE.graphics.newMesh(verts, "triangles")

end

--- The disc is a regular octagon whose flat faces sit on the eight sector
--- centres (vertices at (k + 0.5) * 45deg). Hit testing stays a circle (radius +
--- angle), which is why the debug overlay draws round guides.
--- A regular octagon of circumradius 1, flat face towards +x / +y / ... .
local function buildOctagonMesh()
    local verts = {}
    pushVertex(verts, 0, 0)
    for k = 0, 8 do
        local a = (k + 0.5) * STEP
        pushVertex(verts, math.cos(a), math.sin(a))
    end
    return SE.graphics.newMesh(verts, "fan")
end

--- Octagonal frame between two circumradii (constant face thickness).
---@param rOuter number
---@param rInner number
local function buildOctagonRingMesh(rOuter, rInner)
    local verts = {}
    for k = 0, 7 do
        local a0, a1 = (k + 0.5) * STEP, (k + 1.5) * STEP
        local oc0, os0 = rOuter * math.cos(a0), rOuter * math.sin(a0)
        local oc1, os1 = rOuter * math.cos(a1), rOuter * math.sin(a1)
        local ic0, is0 = rInner * math.cos(a0), rInner * math.sin(a0)
        local ic1, is1 = rInner * math.cos(a1), rInner * math.sin(a1)
        pushTri(verts, oc0, os0, oc1, os1, ic1, is1)
        pushTri(verts, oc0, os0, ic1, is1, ic0, is0)
    end
    return SE.graphics.newMesh(verts, "triangles")
end

local outlineCache = {}
local outlineCount = 0

--- Octagonal stroke band from pixel radius `inner` out to `inner + width`.
---@param inner number
---@param width number
local function getOutlineMesh(inner, width)
    local key = string.format("%.1f|%.1f", inner, width)
    local mesh = outlineCache[key]
    if (mesh == nil) then
        if (outlineCount > 16) then
            outlineCache, outlineCount = {}, 0
        end
        mesh = buildOctagonRingMesh(inner + width, inner)
        outlineCache[key] = mesh
        outlineCount = outlineCount + 1
    end
    return mesh
end

--- One d-pad sector centred on +x (rotate by i * 45deg for sector i). Its outer
--- boundary is the octagon's flat face, so a lit sector ends exactly at the edge.
---@param rInner number
---@param half number
---@param segments number
local function buildSectorMesh(rInner, half, segments)
    local verts = {}
    local face = APOTHEM
    for i = 0, segments - 1 do
        local a0 = -half + (2 * half) * (i / segments)
        local a1 = -half + (2 * half) * ((i + 1) / segments)
        local ix0, iy0 = rInner * math.cos(a0), rInner * math.sin(a0)
        local ix1, iy1 = rInner * math.cos(a1), rInner * math.sin(a1)
        pushTri(verts, ix0, iy0, face, iy0 / ix0 * face, face, iy1 / ix1 * face)
        pushTri(verts, ix0, iy0, face, iy1 / ix1 * face, ix1, iy1)
    end
    return SE.graphics.newMesh(verts, "triangles")
end

local ARROW_POINTS = {
    0.78, 0.00,
    0.48, -0.16,
    0.48, -0.08,
    0.33, -0.08,
    0.33, 0.08,
    0.48, 0.08,
    0.48, 0.16,
}

local function buildArrowMesh()
    local verts = {}
    local tris = SE.math.triangulate(ARROW_POINTS)
    for _, tri in ipairs(tris) do
        pushTri(verts, tri[1], tri[2], tri[3], tri[4], tri[5], tri[6])
    end
    return SE.graphics.newMesh(verts, "triangles")
end

local function buildRectMesh()
    local verts = {}
    pushTri(verts, -0.5, -0.5, 0.5, -0.5, 0.5, 0.5)
    pushTri(verts, -0.5, -0.5, 0.5, 0.5, -0.5, 0.5)
    return SE.graphics.newMesh(verts, "triangles")
end

local function buildMeshes()
    if (MESH.built) then return end
    MESH.circle = buildCircleMesh(64)
    MESH.ring = buildBandMesh(0.93, 1.00, 0, TWO_PI, 72)
    MESH.octagon = buildOctagonMesh()
    MESH.octRing = buildOctagonRingMesh(1.00, 0.93)
    MESH.wedge = buildSectorMesh(HUB, STEP * 0.5, 10)
    MESH.arrow = buildArrowMesh()
    MESH.rect = buildRectMesh()
    MESH.built = true
end

--- True when the string holds anything outside ASCII (Chinese and friends).
---@param s number
---@return boolean
local function hasWideChar(s)
    for i = 1, #s do
        if (string.byte(s, i) >= 0x80) then return true end
    end
    return false
end

local function loadFont(path, size)
    size = math.floor(size + 0.5)
    if (size < 6) then size = 6 end
    local key = tostring(path) .. "|" .. size
    local f = fontCache[key]
    if (f == nil) then
        local ok, font
        if (path) then
            ok, font = pcall(Fonts.New, path, size)
        else
            ok, font = pcall(Fonts.New, nil, size)
        end
        f = (ok and font) or false
        fontCache[key] = f
    end
    return f or nil
end

--- Font and scale for `text` at a requested pixel size.
---@return table|nil font, number scale, number lineHeight
---@param text string
---@param size number
local function fontFor(text, size)
    size = math.floor((size or 16) + 0.5)
    if (size < 6) then size = 6 end

    local path, base, mul
    if (hasWideChar(text)) then
        path, base, mul = VirtualKeyboard.nonEngFont, VirtualKeyboard.nonEngSize, VirtualKeyboard.nonEngScale
    else
        path, base, mul = VirtualKeyboard.engFont, VirtualKeyboard.engSize, VirtualKeyboard.engScale
    end

    local unit = (tonumber(base) or 16) * (tonumber(mul) or 1)
    if (unit <= 0) then unit = size end

    local f = loadFont(path, base)
    if (f) then
        local s = size / unit
        return f, s, f:getHeight() * s
    end
    f = loadFont(nil, size)
    return f, 1, (f and f:getHeight() or size)
end

--- Width of `text` when drawn at `size` pixels (scale included).
---@param text string
---@param size number
local function textWidth(text, size)
    local f, s = fontFor(text, size)
    if (not f) then return 0 end
    return f:getWidth(text) * s
end

--- Draw `text` with its top-left at (x, y), scaled to `size` pixels.
---@param text string
---@param x number
---@param y number
---@param size number
local function drawText(text, x, y, size)
    local f, s = fontFor(text, size)
    if (not f) then return end
    local prev = SE.graphics.getFont()
    SE.graphics.setFont(f)
    SE.graphics.print(text, x, y, 0, s, s)
    if (prev) then SE.graphics.setFont(prev) end
end

--- Draw `text` centred on (cx, cy) at `size` pixels.
---@param text string
---@param cx number
---@param cy number
---@param size number
local function drawTextCentered(text, cx, cy, size)
    local f, s, h = fontFor(text, size)
    if (not f) then return end
    drawText(text, cx - f:getWidth(text) * s * 0.5, cy - h * 0.5, size)
end

--- Font / scale / line height a string would be drawn with (font check helper).
---@param text string
---@param size number
function VirtualKeyboard.FontFor(text, size)
    return fontFor(text, size)
end

function VirtualKeyboard.IsTouchDevice()
    if (love and love.system and love.system.getOS) then
        local os = love.system.getOS()
        if (os == "Android" or os == "iOS" or os == "tvOS") then
            return true
        end
    end
    return false
end

local function loadLayoutOnce()
    if (VirtualKeyboard.loadedLayout) then return end
    VirtualKeyboard.loadedLayout = true
    VirtualKeyboard.LoadLayout()
end

function VirtualKeyboard.SetEnabled(bool)
    bool = not not bool
    VirtualKeyboard.enabled = bool
    VirtualKeyboard.userDisabled = not bool
    if (bool) then
        loadLayoutOnce()
    else
        VirtualKeyboard.ReleaseAll()
        VirtualKeyboard.menuOpen = false
        VirtualKeyboard.deleteMode = false
        VirtualKeyboard.deleteTarget = nil
        VirtualKeyboard.editMode = false
    end
end

function VirtualKeyboard.SetVisible(bool)
    VirtualKeyboard.visible = not not bool
    if (not VirtualKeyboard.visible) then VirtualKeyboard.ReleaseAll() end
end

function VirtualKeyboard.SetAutoDetect(bool)
    VirtualKeyboard.autoDetect = not not bool
    if (VirtualKeyboard.autoDetect) then VirtualKeyboard.userDisabled = false end
end

function VirtualKeyboard.SetTarget(target)
    VirtualKeyboard.target = (target == "Joystick") and "Joystick" or "Keyboard"
end

--- Global default opacity (controls may override it individually).
function VirtualKeyboard.SetAlpha(a)
    if (a ~= nil) then VirtualKeyboard.alpha = clamp(a, 0, 1) end
end

--- Fraction of the disc radius that counts as "no direction".
function VirtualKeyboard.SetDeadzone(v)
    if (v ~= nil) then VirtualKeyboard.deadzone = clamp(v, 0, 0.9) end
end

--- Set how far the dpad's sectors reach past the drawn rim (default 1.25).
function VirtualKeyboard.SetGrabScale(v)
    if (v ~= nil and v >= 1) then VirtualKeyboard.grabScale = clamp(v, 1, 2.5) end
end

--- Extra angle (radians) the finger must rotate past a sector boundary before
--- the direction flips. Bigger = stickier, less chatter near the centre.
function VirtualKeyboard.SetHysteresis(v)
    if (v ~= nil) then VirtualKeyboard.hysteresis = clamp(v, 0, STEP) end
end

--- Draw the real hit area on top of the overlay (grab circle, sector
--- boundaries, dead zone, last press point).
function VirtualKeyboard.SetDebug(bool)
    VirtualKeyboard.debug = not not bool
end

--- Outline around the d-pad octagon. `width` is in screen pixels (0 disables);
--- per-control `outlineWidth` / `outlineColor` override both.
---@param width number
---@param color table
function VirtualKeyboard.SetOutline(width, color)
    if (width ~= nil) then
        VirtualKeyboard.outlineWidth = math.max(0, tonumber(width) or 0)
    end
    if (type(color) == "table") then
        VirtualKeyboard.outlineColor = { color[1], color[2], color[3] }
    end
end

local function safeBounds(w, h)
    local x0, y0, x1, y1 = 0, 0, w, h
    if (SE.window and SE.window.getSafeArea) then
        local ok, sx, sy, sw, sh = pcall(SE.window.getSafeArea)
        if (ok and type(sx) == "number" and type(sy) == "number"
            and type(sw) == "number" and type(sh) == "number"
            and sw > 0 and sh > 0) then
            x0 = math.max(x0, sx)
            y0 = math.max(y0, sy)
            x1 = math.min(x1, sx + sw)
            y1 = math.min(y1, sy + sh)
        end
    end
    if (x1 <= x0 or y1 <= y0) then return 0, 0, w, h end
    return x0, y0, x1 - x0, y1 - y0
end

local function computeFrame(w, h)
    local fx, fy, fw, fh = 0, 0, w, h
    local scale = rawget(_G, "ScreenScale")
    local dx = rawget(_G, "DrawX")
    local dy = rawget(_G, "DrawY")
    local borderMode = rawget(_G, "BORDER_MODE")
    if (borderMode and type(scale) == "number" and scale > 0
        and type(dx) == "number" and type(dy) == "number") then
        local ox, oy = 160, 30
        local border = rawget(_G, "Border")
        if (type(border) == "table" and type(border.GetOpening) == "function") then
            local ok, bx, by = pcall(border.GetOpening)
            if (ok and type(bx) == "number" and type(by) == "number") then
                ox, oy = bx, by
            end
        end
        local cw = rawget(_G, "CANVAS_WIDTH") or 640
        local ch = rawget(_G, "CANVAS_HEIGHT") or 480
        local ax = dx - ox * scale
        local ay = dy - oy * scale
        local aw = (cw + ox * 2) * scale
        local ah = (ch + oy * 2) * scale
        if (aw > 0 and ah > 0) then
            fx, fy, fw, fh = ax, ay, aw, ah
        end
    end
    local sx, sy, sw, sh = safeBounds(w, h)
    local x0 = math.max(fx, sx)
    local y0 = math.max(fy, sy)
    local x1 = math.min(fx + fw, sx + sw)
    local y1 = math.min(fy + fh, sy + sh)
    if (x1 - x0 > w * 0.25 and y1 - y0 > h * 0.25) then
        fx, fy, fw, fh = x0, y0, x1 - x0, y1 - y0
    end
    return fx, fy, fw, fh
end

--- Recompute pixel geometry from the normalized layout (cheap: called per frame).
function VirtualKeyboard.Layout()
    local w, h = SE.graphics.getDimensions()
    local fx, fy, fw, fh = computeFrame(w, h)
    local unit = math.min(fw, fh)
    VirtualKeyboard.screenW = w
    VirtualKeyboard.screenH = h
    VirtualKeyboard.frameX = fx
    VirtualKeyboard.frameY = fy
    VirtualKeyboard.frameW = fw
    VirtualKeyboard.frameH = fh
    for _, ctrl in ipairs(VirtualKeyboard.controls) do
        ctrl.r = (ctrl.fr or 0.07) * unit
        ctrl.cx = fx + (ctrl.nx or 0.5) * fw
        ctrl.cy = fy + (ctrl.ny or 0.5) * fh
        ctrl.x = ctrl.cx - ctrl.r
        ctrl.y = ctrl.cy - ctrl.r
        ctrl.w = ctrl.r * 2
        ctrl.h = ctrl.r * 2
    end
    local bw = math.min(fw * 0.36, unit * 0.44)
    local bh = math.max(34, unit * 0.085)
    VirtualKeyboard.editBar = {
        x = fx + (fw - bw) * 0.5,
        y = fy + unit * 0.03,
        w = bw,
        h = bh,
    }
end

--- Release every simulated key and clear all bindings.
function VirtualKeyboard.ReleaseAll()
    for _, ctrl in ipairs(VirtualKeyboard.controls) do
        applyKeys(ctrl, nil)
        ctrl.pressed = false
        ctrl.dir = -1
        ctrl.boundBy = nil
    end
    VirtualKeyboard.boundTouches = {}
    VirtualKeyboard.uiTouches = {}
end

function VirtualKeyboard.SetEditMode(bool)
    bool = not not bool
    if (bool == VirtualKeyboard.editMode) then return end
    VirtualKeyboard.editMode = bool
    VirtualKeyboard.ReleaseAll()
    if (not bool) then VirtualKeyboard.SaveLayout() end
end

function VirtualKeyboard.Update()
    flushEvents()
    if (VirtualKeyboard.autoDetect and not VirtualKeyboard.enabled
        and not VirtualKeyboard.userDisabled and VirtualKeyboard.IsTouchDevice()) then
        VirtualKeyboard.enabled = true
        loadLayoutOnce()
    end
    if (not VirtualKeyboard.enabled or not VirtualKeyboard.visible) then
        VirtualKeyboard.ReleaseAll()
        return
    end
    VirtualKeyboard.Layout()
    if (VirtualKeyboard.menuOpen) then VirtualKeyboard.MenuLayout() end
end

---@param x number
---@param y number
---@param kindOnly string|nil when set, only controls of this kind are considered
local function hitTest(x, y, kindOnly)
    for i = #VirtualKeyboard.controls, 1, -1 do
        local ctrl = VirtualKeyboard.controls[i]
        if (ctrl.enabled and (not kindOnly or ctrl.kind == kindOnly)) then
            local pad = (ctrl.kind == "dpad") and VirtualKeyboard.grabScale or VirtualKeyboard.hitPadding
            local dx, dy = x - ctrl.cx, y - ctrl.cy
            local rr = ctrl.r * pad
            if (dx * dx + dy * dy <= rr * rr) then
                return ctrl
            end
        end
    end
    return nil
end

local TAN22_5 = math.tan(math.pi / 8)

--- Which of the 8 sectors a vector falls into, without atan: atan2 is missing on
--- the Lua 5.4 fallback build of LOVE, so two slope comparisons decide it.
---@param dx number
---@param dy number
---@return integer 0=right, 1=down-right, 2=down ... 7=up-right
local function sectorOf(dx, dy)
    local adx, ady = math.abs(dx), math.abs(dy)
    if (ady <= adx * TAN22_5) then return (dx >= 0) and 0 or 4 end
    if (adx <= ady * TAN22_5) then return (dy >= 0) and 2 or 6 end
    if (dx >= 0) then return (dy >= 0) and 1 or 7 end
    return (dy >= 0) and 3 or 5
end

--- Recompute the sector a finger sits in and press / release accordingly.
--- The sector is decided by direction only (works however far past the rim the
--- finger slides), and a held sector needs more than half a sector PLUS
--- `hysteresis` of rotation before it flips, or the direction chatters.
---@param ctrl table
---@param x number
---@param y number
local function updateDirection(ctrl, x, y)
    local dx, dy = x - ctrl.cx, y - ctrl.cy
    local dist = math.sqrt(dx * dx + dy * dy)
    local dir = -1
    if (dist > ctrl.r * VirtualKeyboard.deadzone) then
        dir = sectorOf(dx, dy)
        if (ctrl.dir >= 0 and dir ~= ctrl.dir) then
            local delta = ((dir - ctrl.dir + 4) % 8) - 4
            if (delta == 1 or delta == -1) then
                local t = ctrl.dir * STEP + delta * (STEP * 0.5 + VirtualKeyboard.hysteresis)
                local cross = math.cos(t) * dy - math.sin(t) * dx
                if (delta * cross <= 0) then dir = ctrl.dir end
            end
        end
    end
    if (dir ~= ctrl.dir) then
        ctrl.dir = dir
        applyKeys(ctrl, dirKeys(ctrl, dir))
    end
end

--- Drop a binding and release whatever it was holding. Does NOT run the tap
--- semantics (edit-mode toggle), so it is safe for a stale binding.
---@return table|nil slot
---@param id string
local function releaseTouch(id)
    local slot = VirtualKeyboard.boundTouches[id]
    if (not slot) then return nil end
    VirtualKeyboard.boundTouches[id] = nil
    local ctrl = slot.ctrl
    if (ctrl.boundBy == id) then
        ctrl.boundBy = nil
        ctrl.pressed = false
        ctrl.dir = -1
        applyKeys(ctrl, nil)
    end
    return slot
end

function VirtualKeyboard.TouchPressed(id, x, y)
    if (not VirtualKeyboard.enabled or not VirtualKeyboard.visible) then return false end
    releaseTouch(id)

    VirtualKeyboard.lastPress = { x = x, y = y }

    if (VirtualKeyboard.menuOpen) then
        local item = menuHit(x, y)
        if (item and not item.disabled) then
            VirtualKeyboard.uiTouches[id] = { item = item, x = x, y = y }
        else
            VirtualKeyboard.uiTouches[id] = true
        end
        if (not item and not inMenuPanel(x, y)) then
            VirtualKeyboard.SetMenuOpen(false)
        end
        return true
    end

    if (VirtualKeyboard.deleteMode) then
        VirtualKeyboard.uiTouches[id] = true
        local target = hitTest(x, y)
        if (target) then
            if (isProtectedControl(target)) then
                return true
            end
            if (VirtualKeyboard.deleteTarget == target) then
                VirtualKeyboard.RemoveControl(target.id)
                VirtualKeyboard.SaveLayout()
                VirtualKeyboard.deleteTarget = nil
                VirtualKeyboard.deleteMode = false
                toast("deleted")
            else
                VirtualKeyboard.deleteTarget = target
            end
        else
            VirtualKeyboard.deleteTarget = nil
            VirtualKeyboard.deleteMode = false
        end
        return true
    end

    if (VirtualKeyboard.editMode) then
        local bar = VirtualKeyboard.editBar
        if (bar and x >= bar.x and x <= bar.x + bar.w
            and y >= bar.y and y <= bar.y + bar.h) then
            VirtualKeyboard.uiTouches[id] = { editDone = true }
            return true
        end
    end

    local ctrl = hitTest(x, y)
    if (not ctrl) then return false end

    local slot = {
        ctrl = ctrl,
        startX = x, startY = y,
        offX = x - ctrl.cx, offY = y - ctrl.cy,
        moved = false,
    }
    VirtualKeyboard.boundTouches[id] = slot

    if (VirtualKeyboard.editMode) then
        return true
    end

    if (ctrl.kind == "dpad") then
        if (ctrl.boundBy and ctrl.boundBy ~= id) then
            VirtualKeyboard.boundTouches[id] = nil
            return false
        end
        ctrl.boundBy = id
        ctrl.pressed = true
        updateDirection(ctrl, x, y)
        return true
    end

    if (ctrl.boundBy and ctrl.boundBy ~= id) then
        VirtualKeyboard.boundTouches[id] = nil
        return false
    end
    ctrl.boundBy = id
    ctrl.pressed = true
    applyKeys(ctrl, ctrl.key and { ctrl.key } or nil)
    return true
end

function VirtualKeyboard.TouchMoved(id, x, y)
    if (VirtualKeyboard.uiTouches[id]) then return true end
    local slot = VirtualKeyboard.boundTouches[id]
    if (not slot) then return false end
    local ctrl = slot.ctrl

    if (math.abs(x - slot.startX) + math.abs(y - slot.startY) > 6) then
        slot.moved = true
    end

    if (VirtualKeyboard.editMode) then
        if (slot.moved) then
            local fx, fy, fw, fh = getFrame()
            local nx = (x - slot.offX - fx) / fw
            local ny = (y - slot.offY - fy) / fh
            ctrl.nx, ctrl.ny = clampToBounds(nx, ny, ctrl.fr)
            VirtualKeyboard.Layout()
        end
        return true
    end

    if (ctrl.kind == "dpad") then
        updateDirection(ctrl, x, y)
    else
        local other = hitTest(x, y, "button")
        if (other and other ~= ctrl
            and (other.boundBy == nil or other.boundBy == id)) then
            if (ctrl.boundBy == id) then
                applyKeys(ctrl, nil)
                ctrl.pressed = false
                ctrl.boundBy = nil
            end
            ctrl = other
            ctrl.boundBy = id
            ctrl.pressed = true
            applyKeys(ctrl, ctrl.key and { ctrl.key } or nil)
            slot.ctrl = ctrl
        end
    end
    return true
end

function VirtualKeyboard.TouchReleased(id, x, y)
    local entry = VirtualKeyboard.uiTouches[id]
    if (entry) then
        VirtualKeyboard.uiTouches[id] = nil
        if (type(entry) == "table") then
            if (entry.editDone) then
                if (VirtualKeyboard.editMode) then VirtualKeyboard.SetEditMode(false) end
            elseif (entry.item) then
                local item = entry.item
                local hit = (type(x) == "number" and type(y) == "number") and menuHit(x, y) or nil
                if (VirtualKeyboard.menuOpen and not item.disabled and item.act and hit == item) then
                    item.act()
                end
            end
        end
        return true
    end

    local slot = VirtualKeyboard.boundTouches[id]
    if (not slot) then return false end
    local ctrl = slot.ctrl
    releaseTouch(id)

    if (VirtualKeyboard.editMode) then
        if (not slot.moved and ctrl.fn == "layout") then
            VirtualKeyboard.SetEditMode(false)
        elseif (slot.moved) then
            VirtualKeyboard.SaveLayout()
        end
        return true
    end

    if (not slot.moved and ctrl.fn == "layout") then
        VirtualKeyboard.SetEditMode(true)
    elseif (not slot.moved and ctrl.fn == "menu") then
        VirtualKeyboard.SetMenuOpen(not VirtualKeyboard.menuOpen)
    end
    return true
end

function VirtualKeyboard.MousePressed(sx, sy)
    if (not VirtualKeyboard.enabled or not VirtualKeyboard.visible) then return false end
    return VirtualKeyboard.TouchPressed(MOUSE_TOUCH_ID, sx, sy)
end

--- Desktop helper: a drag with the button held == sliding a finger.
function VirtualKeyboard.MouseMoved(sx, sy)
    return VirtualKeyboard.TouchMoved(MOUSE_TOUCH_ID, sx, sy)
end

function VirtualKeyboard.MouseReleased(sx, sy)
    return VirtualKeyboard.TouchReleased(MOUSE_TOUCH_ID, sx, sy)
end

local function drawDisc(ctrl)
    local a = alphaOf(ctrl)
    local r = ctrl.r
    local cx, cy = ctrl.cx, ctrl.cy

    if (ctrl.pressed) then
        local outer = r * VirtualKeyboard.grabScale
        setColor(VirtualKeyboard.rimColor, 0.26)
        SE.graphics.draw(MESH.ring, cx, cy, 0, outer, outer)
    end

    setColor(VirtualKeyboard.baseColor, clamp(a + 0.12, 0, 1))
    SE.graphics.draw(MESH.octagon, cx, cy, 0, r, r)
    setColor(VirtualKeyboard.idleColor, clamp(a + 0.16, 0, 1))
    local hub = r * HUB / APOTHEM
    SE.graphics.draw(MESH.octagon, cx, cy, 0, hub, hub)

    for i = 0, 7 do
        local active = (i == ctrl.dir)
        if (active) then
            setColor(ctrl.color, clamp(a + 0.5, 0.88, 1))
        else
            setColor(VirtualKeyboard.idleColor, clamp(a + 0.08, 0, 0.9))
        end
        SE.graphics.draw(MESH.wedge, cx, cy, i * STEP, r, r)
    end

    local arrowSize = r * 0.55
    local offset = r * 0.36
    for i = 0, 7 do
        local ang = i * STEP
        local active = (i == ctrl.dir)
        local dx = cx + math.cos(ang) * offset
        local dy = cy + math.sin(ang) * offset
        if (active) then
            setColor(VirtualKeyboard.textColor, 1)
            local sc = arrowSize * 1.12
            SE.graphics.draw(MESH.arrow, dx, dy, ang, sc, sc)
        else
            setColor(VirtualKeyboard.iconColor, clamp(a + 0.34, 0.6, 0.95))
            SE.graphics.draw(MESH.arrow, dx, dy, ang, arrowSize, arrowSize)
        end
    end

    setColor(VirtualKeyboard.rimColor, clamp(a + 0.42, 0.75, 1))
    SE.graphics.draw(MESH.octRing, cx, cy, 0, r, r)

    local ow = ctrl.outlineWidth or VirtualKeyboard.outlineWidth
    if (ow and ow > 0) then
        setColor(ctrl.outlineColor or VirtualKeyboard.outlineColor, clamp(a + 0.3, 0.6, 1))
        SE.graphics.draw(getOutlineMesh(r, ow), cx, cy, 0, 1, 1)
    end
end

local function drawIcon(ctrl, a)
    local r = ctrl.r
    local cx, cy = ctrl.cx, ctrl.cy
    setColor(VirtualKeyboard.iconColor, clamp(a + 0.45, 0.88, 1))
    if (ctrl.icon == "bars") then
        local bw, bh = r * 0.84, r * 0.15
        for i = -1, 1 do
            SE.graphics.draw(MESH.rect, cx, cy + i * r * 0.32, 0, bw, bh)
        end
    elseif (ctrl.icon == "move") then
        local s = r * 0.42
        for i = 0, 3 do
            SE.graphics.draw(MESH.arrow, cx, cy, i * QUARTER, s, s)
        end
    end
end

local function drawLabel(ctrl, a)
    local text = ctrl.label
    if (not text or text == "") then return end
    setColor(VirtualKeyboard.textColor, clamp(a + 0.48, 0.9, 1))
    local size = ctrl.r * 0.95
    local maxW = ctrl.r * 1.55
    while (size > 8 and textWidth(text, size) > maxW) do size = size - 1 end
    drawTextCentered(text, ctrl.cx, ctrl.cy, size)
end

local function drawButton(ctrl)
    local a = alphaOf(ctrl)
    local r = ctrl.r * (ctrl.pressed and 0.94 or 1)
    local cx, cy = ctrl.cx, ctrl.cy

    if (ctrl.pressed) then
        setColor(ctrl.color, clamp(a + 0.55, 0.95, 1))
    else
        setColor(mixColor(VirtualKeyboard.baseColor, ctrl.color, 0.4), clamp(a + 0.08, 0, 1))
    end
    SE.graphics.draw(MESH.circle, cx, cy, 0, r, r)

    if (ctrl.pressed) then
        setColor(VirtualKeyboard.textColor, 1)
    else
        setColor(ctrl.color, clamp(a + 0.38, 0.78, 1))
    end
    SE.graphics.draw(MESH.ring, cx, cy, 0, r, r)

    if (ctrl.icon) then
        drawIcon(ctrl, a)
    else
        drawLabel(ctrl, a)
    end
end

local function drawHintText(text, size, centerX, topY)
    local tw = textWidth(text, size)
    setColor(VirtualKeyboard.baseColor, 0.78)
    SE.graphics.draw(MESH.rect, centerX, topY + size * 0.55, 0, tw + size * 0.9, size * 1.5)
    setColor(VirtualKeyboard.textColor, 0.96)
    drawText(text, centerX - tw * 0.5, topY, size)
end

local function drawEditOverlay()
    local bar = VirtualKeyboard.editBar
    if (not bar) then return end
    local fx, fy, fw, fh = getFrame()
    local unit = math.min(fw, fh)
    local pressed = false
    for _, v in pairs(VirtualKeyboard.uiTouches) do
        if (type(v) == "table" and v.editDone) then pressed = true break end
    end
    setColor(VirtualKeyboard.rimColor, 0.9)
    SE.graphics.draw(MESH.rect, bar.x + bar.w * 0.5, bar.y + bar.h * 0.5, 0, bar.w + 4, bar.h + 4)
    if (pressed) then
        setColor({ 0.26, 0.70, 0.46 }, 0.98)
    else
        setColor({ 0.18, 0.54, 0.38 }, 0.96)
    end
    SE.graphics.draw(MESH.rect, bar.x + bar.w * 0.5, bar.y + bar.h * 0.5, 0, bar.w, bar.h)
    local label = VirtualKeyboard.L("done")
    local fs = math.max(12, bar.h * 0.5)
    while (fs > 10 and textWidth(label, fs) > bar.w - 16) do fs = fs - 1 end
    setColor(VirtualKeyboard.textColor, 0.98)
    drawTextCentered(label, bar.x + bar.w * 0.5, bar.y + bar.h * 0.5, fs)
    local hint = VirtualKeyboard.L("edit_hint")
    local hs = math.max(13, unit * 0.032)
    while (hs > 11 and textWidth(hint, hs) > fw * 0.78) do hs = hs - 1 end
    drawHintText(hint, hs, fx + fw * 0.5, bar.y + bar.h + unit * 0.014)
end

local function drawDeleteHint()
    local fx, fy, fw, fh = getFrame()
    local unit = math.min(fw, fh)
    local key = VirtualKeyboard.deleteTarget and "delete_confirm_hint" or "delete_hint"
    local text = VirtualKeyboard.L(key)
    local size = math.max(13, unit * 0.032)
    while (size > 11 and textWidth(text, size) > fw * 0.78) do size = size - 1 end
    drawHintText(text, size, fx + fw * 0.5, fy + unit * 0.028)
end

local function drawDeleteHighlight()
    local target = VirtualKeyboard.deleteTarget
    if (not target or not target.enabled) then return end
    local r = target.r * 1.12
    setColor({ 1.00, 0.28, 0.30 }, 0.95)
    SE.graphics.draw(MESH.ring, target.cx, target.cy, 0, r, r)
end

--- Draw the menu panel: a backing rect, the title and one row per entry.
local function drawMenu()
    local r = VirtualKeyboard.menuRect
    if (not r) then return end
    local pad = (VirtualKeyboard.menuItems[1] and VirtualKeyboard.menuItems[1].x - r.x) or 8

    setColor(VirtualKeyboard.rimColor, 0.85)
    SE.graphics.draw(MESH.rect, r.x + r.w * 0.5, r.y + r.h * 0.5, 0, r.w + 4, r.h + 4)
    setColor(VirtualKeyboard.baseColor, 0.96)
    SE.graphics.draw(MESH.rect, r.x + r.w * 0.5, r.y + r.h * 0.5, 0, r.w, r.h)

    local titleSize = math.max(12, (VirtualKeyboard.menuItems[1] and VirtualKeyboard.menuItems[1].h * 0.5) or 16)
    setColor(VirtualKeyboard.iconColor, 0.95)
    local title
    if (VirtualKeyboard.menuPage == "addkey") then
        local pages = math.max(1, math.ceil(#keyChoices / VirtualKeyboard.keysPerPage))
        title = VirtualKeyboard.L("pick_key") .. string.format("  %d/%d", VirtualKeyboard.keyPage + 1, pages)
    elseif (VirtualKeyboard.menuPage == "addpad") then
        title = VirtualKeyboard.L("pick_scheme")
    elseif (VirtualKeyboard.menuPage == "confirm_reset") then
        title = VirtualKeyboard.L("reset_confirm")
    else
        title = VirtualKeyboard.deleteMode and VirtualKeyboard.L("delete_hint") or VirtualKeyboard.L("title")
    end
    drawText(title, r.x + (r.w - textWidth(title, titleSize)) * 0.5, r.y + pad * 0.5, titleSize)

    for _, item in ipairs(VirtualKeyboard.menuItems) do
        if (item.x) then
            local pressed = false
            for _, v in pairs(VirtualKeyboard.uiTouches) do
                if (type(v) == "table" and v.item == item) then pressed = true break end
            end
            if (item.disabled) then
                setColor(VirtualKeyboard.idleColor, 0.42)
            elseif (pressed) then
                if (item.danger) then
                    setColor({ 0.72, 0.25, 0.25 }, 0.98)
                else
                    setColor({ 0.34, 0.42, 0.58 }, 0.98)
                end
            elseif (item.danger) then
                setColor({ 0.34, 0.13, 0.15 }, 0.94)
            else
                setColor(VirtualKeyboard.idleColor, 0.92)
            end
            SE.graphics.draw(MESH.rect, item.x + item.w * 0.5, item.y + item.h * 0.5, 0, item.w - 4, item.h - 4)

            local text = item.raw and item.label or VirtualKeyboard.L(item.label)
            local fs = math.floor(item.h * 0.5)
            while (fs > 8 and textWidth(text, fs) > item.w - 8) do fs = fs - 1 end
            if (item.disabled) then
                setColor(VirtualKeyboard.textColor, 0.38)
            else
                setColor(VirtualKeyboard.textColor, 0.98)
            end
            local ty = item.y + item.h * 0.5 - fs * 0.6
            if (item.hint) then ty = item.y + item.h * 0.28 end
            drawText(text, item.x + (item.w - textWidth(text, fs)) * 0.5, ty, fs)

            if (item.hint) then
                local hs = math.max(8, math.floor(fs * 0.7))
                setColor(VirtualKeyboard.iconColor, item.disabled and 0.35 or 0.9)
                drawText(item.hint, item.x + (item.w - textWidth(item.hint, hs)) * 0.5,
                    item.y + item.h * 0.58, hs)
            end
        end
    end
end

local function drawToast()
    if (not VirtualKeyboard.toastText) then return end
    local now = (SE.timer and SE.timer.getTime) and SE.timer.getTime() or 0
    if (now > VirtualKeyboard.toastUntil) then
        VirtualKeyboard.toastText = nil
        return
    end
    local w = VirtualKeyboard.screenW or SE.graphics.getWidth()
    local h = VirtualKeyboard.screenH or SE.graphics.getHeight()
    local size = math.max(13, math.min(w, h) * 0.045)
    local tw = textWidth(VirtualKeyboard.toastText, size)
    setColor(VirtualKeyboard.baseColor, 0.85)
    SE.graphics.draw(MESH.rect, w * 0.5, h * 0.14, 0, tw + 24, size * 1.8)
    setColor(VirtualKeyboard.textColor, 0.98)
    drawText(VirtualKeyboard.toastText, w * 0.5 - tw * 0.5, h * 0.14 - size * 0.6, size)
end

local function drawDebugDisc(ctrl)
    local cx, cy, r = ctrl.cx, ctrl.cy, ctrl.r
    local outer = r * VirtualKeyboard.grabScale
    local inner = r * VirtualKeyboard.deadzone

    setColor({ 0.30, 1.00, 0.45 }, 0.85)
    SE.graphics.draw(MESH.ring, cx, cy, 0, outer, outer)

    setColor({ 1.00, 0.72, 0.20 }, 0.70)
    local len = outer - inner
    for i = 0, 7 do
        local a = (i + 0.5) * STEP
        local mx = cx + math.cos(a) * (inner + len * 0.5)
        local my = cy + math.sin(a) * (inner + len * 0.5)
        SE.graphics.draw(MESH.rect, mx, my, a, len, 3)
    end

    setColor({ 1.00, 0.30, 0.35 }, 0.80)
    SE.graphics.draw(MESH.ring, cx, cy, 0, inner, inner)
end

local function drawDebugOverlay()
    for _, ctrl in ipairs(VirtualKeyboard.controls) do
        if (ctrl.enabled and ctrl.kind == "dpad") then drawDebugDisc(ctrl) end
    end

    local lp = VirtualKeyboard.lastPress
    if (lp) then
        setColor({ 1.00, 0.20, 0.60 }, 0.95)
        SE.graphics.draw(MESH.circle, lp.x, lp.y, 0, 7, 7)
    end

    local dpad = nil
    for _, ctrl in ipairs(VirtualKeyboard.controls) do
        if (ctrl.kind == "dpad") then dpad = ctrl break end
    end
    if (dpad) then
        setColor({ 1, 1, 1 }, 0.95)
        drawText(string.format("dir=%d  grab=%.2fr  hyst=%.0fdeg",
            dpad.dir, VirtualKeyboard.grabScale, math.deg(VirtualKeyboard.hysteresis)),
            dpad.cx - dpad.r, dpad.cy - dpad.r - 26, 18)
    end
end

function VirtualKeyboard.Draw()
    if (not VirtualKeyboard.enabled or not VirtualKeyboard.visible) then return end
    buildMeshes()

    for _, ctrl in ipairs(VirtualKeyboard.controls) do
        if (ctrl.enabled) then
            if (ctrl.kind == "dpad") then
                drawDisc(ctrl)
            else
                drawButton(ctrl)
            end
        end
    end

    if (VirtualKeyboard.deleteMode) then
        drawDeleteHighlight()
        drawDeleteHint()
    end
    if (VirtualKeyboard.menuOpen) then drawMenu() end
    drawToast()
    if (VirtualKeyboard.debug) then drawDebugOverlay() end
    if (VirtualKeyboard.editMode) then drawEditOverlay() end

    SE.graphics.setColor(1, 1, 1, 1)
end

buildDefaultControls()

return VirtualKeyboard
