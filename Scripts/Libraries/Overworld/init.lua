Layers.new_layer("Background", -100)
Layers.new_layer("Map", 0)
Layers.new_layer("BelowPlayer", 49)
Layers.new_layer("Player", 50)
Layers.new_layer("UponPlayer", 51)
Layers.new_layer("GUI", 80)
Layers.new_layer("TOP", 100)
Layers.new_layer("DEBUG", 200)

--- Describe a module name as a project-relative file path, for filesystem probes.
---@param module_name string e.g. "Game.Logics.items"
---@return string e.g. "Game/Logics/items.lua"
local function owModulePathOf(module_name)
    return (module_name:gsub("%.", "/")) .. ".lua"
end

--- Test whether a file exists on disk.
--- LÖVE 11 returns a table from getInfo, LÖVE 12 returns the info directly.
---@param file_path string
---@return boolean
local function owFileExists(file_path)
    if (not file_path) or (file_path == "") then return false end

    local ok, info = pcall(function()
        return SE.filesystem.getInfo and SE.filesystem.getInfo(file_path)
    end)
    if (ok and info) then return true end

    local readable, content = pcall(love.filesystem.read, file_path, 1)
    return (readable and content ~= nil)
end

--- Require the first module that exists among `roots`, Game area first.
--- Existence is probed on disk, so a module that exists but throws is reported
--- as a real error rather than taken for a missing candidate.
---@param roots string[] Module prefixes to try, in order.
---@param name string Module name suffix.
---@return any loaded
---@return string|nil module_name
local function owRequireGameFirst(roots, name)
    local first_error = nil
    local first_error_module = nil

    for _, root in ipairs(roots) do
        local module_name = root .. name
        if (owFileExists(owModulePathOf(module_name))) then
            local ok, loaded = pcall(require, module_name)
            if (ok and loaded) then
                if (first_error) then
                    print("[Overworld] WARNING: '" .. tostring(first_error_module) ..
                        "' exists but failed to load; using " .. module_name .. " instead.")
                    print("[Overworld]   " .. tostring(first_error))
                elseif (root ~= roots[1]) then
                    print("[Overworld] WARNING: '" .. name .. "' not found in " ..
                        roots[1] .. " (fell back to " .. module_name .. ").")
                end
                return loaded, module_name
            end

            if (not first_error) then
                first_error = loaded
                first_error_module = module_name
            end

            print("[Overworld] Error loading '" .. module_name .. "': " .. tostring(loaded))
        end
    end
    return nil, nil
end

DATA = DATA or require("Game.Logics")
FLAG = DATA.flags
CHEST = DATA.chests

ITEMS = ITEMS or owRequireGameFirst({
    "Game.Logics."
}, "items")

if (not ITEMS) then
    print("[Overworld] WARNING: items table not found under Game.Logics.")
end

DATA.room = Scenes.name_current

local function clamp(v, max, min)
    return (math.max(math.min(max, v), min))
end

function GetRelativePos(x, y)
    local rx = clamp(Camera.x, (Camera.max_x or math.huge), (Camera.min_x or -math.huge))
    local ry = clamp(Camera.y, (Camera.max_y or math.huge), (Camera.min_y or -math.huge))
    return rx - 320 + x, ry - 240 + y
end

--- Shared bordered panel used by dialogs, the save page, the chest page and the
--- STAT menu. `white` / `black` are exposed so callers can tint the panel.
function SpawnBlock(x, y, width, height, thickness)
    local block = {
        x = x,
        y = y,
        w = width,
        h = height,
        t = thickness,
    }

    local white = Sprites.CreateSprite("px.png", "GUI")
    white:Scale(block.w + thickness * 2, block.h + thickness * 2)
    white:MoveTo(block.x, block.y)
    local black = Sprites.CreateSprite("px.png", "GUI")
    black.color = {0, 0, 0}
    black:Scale(block.w, block.h)
    black:MoveTo(block.x, block.y)

    block.Destroy = function (self)
        white:Destroy()
        black:Destroy()
        block = nil
    end

    block.Hide = function (self)
        white.alpha = 0
        black.alpha = 0
    end

    block.Show = function (self)
        white.alpha = 1
        black.alpha = 1
    end

    block.UpdatePos = function (self, _x, _y)
        white:MoveTo(_x, _y)
        black:MoveTo(_x, _y)
    end

    block.white = white
    block.black = black

    return block
end

local path = (...):match("(.-)[^%.]+$")
local overworld = {
    _alpha = 0,
    _pages = {
        save = require(path .. "Overworld.Pages.save"),
        chest = require(path .. "Overworld.Pages.chest")
    },
    map = require(path .. "Overworld.map"),
    stat = require(path .. "Overworld.stat"),
    inst = {},
    interacts = {},
    ui_prefer = "auto",
    ui_threshold = 240,

    _enc = {
        _type = "default",
        _init = false,
        _spawned = false,
        time = 0,

        _scene = "",
        _game  = ""
    },
    _friskdance = Global.GetVariable("EnableFriskDance"),
    _encounter_flag = nil,
    target_scene = "",
    _leaving = false,

    debug = false,
    follow_player = true,
}

local dialog_just_closed = false
local dialog_lock_pending = false

local ALIGN_X_VALUES = { left = true, center = true, right = true }
local ALIGN_Y_VALUES = { top = true, center = true, bottom = true }
local map_align_x = nil
local map_align_y = nil

--- Pick a valid alignment name, falling back to "center".
---@param value any
---@param allowed table<string, boolean>
---@param fallback string
---@return string
local function resolve_align(value, allowed, fallback)
    if (type(value) == "string" and allowed[value]) then return value end
    return fallback
end
function overworld.JustOnDialog()
    dialog_just_closed = true
    dialog_lock_pending = true
end

Overworld = overworld
Map = overworld.map
World = overworld.map.world
Char = overworld.map.char
Char.friskdance = overworld._friskdance
Stat = overworld.stat
Save = overworld._pages.save
Chest = overworld._pages.chest
Step = require(path .. "Overworld.encounter")

--- Canvas-space Y of the player sprite (0-480), or nil before the map is ready.
--- Uses the same camera clamping as GetRelativePos.
function overworld.GetPlayerScreenY()
    local spr = Char and Char.currentSprite
    if (not spr) then return nil end
    local ry = clamp(Camera.y, (Camera.max_y or math.huge), (Camera.min_y or -math.huge))
    return spr.y + 240 - ry
end

---Mirror a canvas Y across the horizontal midline (y = 240).
---@param y number
function overworld.FlipY(y)
    return 480 - y
end

--- Which side the overlay UI (dialogs, the stat menu) opens on.
--- `ui_prefer` pins "up" / "down"; the default "auto" opens above the player
--- once it drops below `ui_threshold`.
function overworld.ResolveUIPosition()
    local pref = overworld.ui_prefer
    if (pref == "up" or pref == "down") then
        return pref
    end

    local sy = overworld.GetPlayerScreenY()
    if (not sy) then return "down" end

    return (sy > (overworld.ui_threshold or 320)) and "up" or "down"
end

--- Restrict the camera to the map's ACTUAL tile coverage. map.width * tilewidth
--- is wrong: tile layers carry their own offset and infinite chunks may sit at
--- negative tile coordinates. Tiled pixels are drawn at 2x (one overworld unit =
--- 2 Tiled px), and Camera.x/y is the world point at the screen centre, clamped
--- to the covered rect minus half a viewport.
function overworld.AutoCameraBounds()
    local m = overworld.map._map
    if (not m) then return end

    local tw = m.tilewidth
    local th = m.tileheight
    local props = m.properties or {}
    local align_x = resolve_align(map_align_x or props.align_x, ALIGN_X_VALUES, "center")
    local align_y = resolve_align(map_align_y or props.align_y, ALIGN_Y_VALUES, "center")

    local min_px_x, min_px_y, max_px_x, max_px_y
    local function union(x0, y0, x1, y1)
        if (not min_px_x) then
            min_px_x, min_px_y, max_px_x, max_px_y = x0, y0, x1, y1
        else
            min_px_x = math.min(min_px_x, x0)
            min_px_y = math.min(min_px_y, y0)
            max_px_x = math.max(max_px_x, x1)
            max_px_y = math.max(max_px_y, y1)
        end
    end

    local function union_image_layer(layer)
        local image = layer.image
        if (type(image) == "string" or not image or not image.getDimensions) then return end
        local iw, ih = image:getDimensions()
        local lx, ly = layer.x or 0, layer.y or 0
        union(lx, ly, lx + iw, ly + ih)
    end

    for _, layer in ipairs(m.layers) do
        if (layer.visible ~= false) then
            if (layer.type == "imagelayer") then
                union_image_layer(layer)
            elseif (layer.type == "tilelayer") then
                if (layer.chunks) then
                    for _, chunk in ipairs(layer.chunks) do
                        if (chunk.data) then
                            for cy = 1, chunk.height do
                                for cx = 1, chunk.width do
                                    local tile = chunk.data[cy] and chunk.data[cy][cx]
                                    if (tile) then
                                        union(
                                            (chunk.x + cx - 1) * tw,
                                            (chunk.y + cy - 1) * th,
                                            (chunk.x + cx)     * tw,
                                            (chunk.y + cy)     * th
                                        )
                                    end
                                end
                            end
                        end
                    end
                else
                    local ox = layer.x or 0
                    local oy = layer.y or 0
                    for ly = 1, layer.height do
                        for lx = 1, layer.width do
                            local tile = layer.data and layer.data[ly] and layer.data[ly][lx]
                            if (tile) then
                                union(
                                    ox + (lx - 1) * tw,
                                    oy + (ly - 1) * th,
                                    ox + lx * tw,
                                    oy + ly * th
                                )
                            end
                        end
                    end
                end
            end
        end
    end

    if (not min_px_x) then return end

    local sx_l = min_px_x * 2
    local sx_r = max_px_x * 2
    local sy_t = min_px_y * 2
    local sy_b = max_px_y * 2

    local view_w = CANVAS_WIDTH
    local view_h = CANVAS_HEIGHT
    local hw = view_w * 0.5
    local hh = view_h * 0.5

    local min_x, max_x
    if ((sx_r - sx_l) >= view_w) then
        min_x = sx_l + hw
        max_x = sx_r - hw
    elseif (align_x == "left") then
        min_x = sx_l + hw
        max_x = min_x
    elseif (align_x == "right") then
        max_x = sx_r - hw
        min_x = max_x
    else
        min_x = (sx_l + sx_r) * 0.5
        max_x = min_x
    end

    local min_y, max_y
    if ((sy_b - sy_t) >= view_h) then
        min_y = sy_t + hh
        max_y = sy_b - hh
    elseif (align_y == "top") then
        min_y = sy_t + hh
        max_y = min_y
    elseif (align_y == "bottom") then
        max_y = sy_b - hh
        min_y = max_y
    else
        min_y = (sy_t + sy_b) * 0.5
        max_y = min_y
    end

    Camera:setBounds(min_x, min_y, max_x, max_y)
end

--- Pin where a map smaller than the 16x12 viewport sits on screen. Only the
--- axes the map is smaller on use the setting; larger axes still scroll.
---@param horizontal string|nil `"left"`, `"center"` (default) or `"right"`.
---@param vertical string|nil `"top"`, `"center"` (default) or `"bottom"`.
function overworld.SetMapAlign(horizontal, vertical)
    if (horizontal ~= nil and not ALIGN_X_VALUES[horizontal]) then
        print("[Overworld] WARNING: invalid map align_x '" .. tostring(horizontal) .. "'; using center.")
    end
    if (vertical ~= nil and not ALIGN_Y_VALUES[vertical]) then
        print("[Overworld] WARNING: invalid map align_y '" .. tostring(vertical) .. "'; using center.")
    end
    map_align_x = resolve_align(horizontal or "center", ALIGN_X_VALUES, "center")
    map_align_y = resolve_align(vertical or "center", ALIGN_Y_VALUES, "center")
    if (overworld.map and overworld.map._map) then
        overworld.AutoCameraBounds()
    end
end

--- Resolve a map path, Game area first: a copy at "Game/<path>" wins.
--- STI resolves tile images relative to the map file, so a Game-side override
--- must ship its own ../images/ tree. Only the map file itself is redirected.
---@param lua_file string Path as given by the scene.
---@return string The path that should be handed to STI.
function overworld.ResolveMapPath(lua_file)
    if (not lua_file) or (type(lua_file) ~= "string") then
        return lua_file
    end

    if (lua_file:sub(1, 1) == "/") then return lua_file end
    if (lua_file:sub(1, #"Game/") == "Game/") then return lua_file end

    local game_path = "Game/" .. lua_file
    if (owFileExists(game_path)) then
        return game_path
    end

    return lua_file
end

function overworld.Init(lua_file)
    overworld.ClearInteracts()
    map_align_x = nil
    map_align_y = nil
    overworld.map.Init(lua_file)
    overworld.AutoCameraBounds()
end

--- Register a handler for a custom Tiled object layer before `Init`.
---@param layer_name string
---@param handler function
---@param color table|nil
---@param angle number|nil
---@return table bucket
function overworld.RegisterMapObject(layer_name, handler, color, angle)
    return overworld.map.RegisterLayerHandler(layer_name, handler, color, angle)
end

function overworld.CalcNextEXP()
    local next_row = DATA.lv_data[DATA.player.lv + 1]
    if (not next_row) then return 0 end
    return next_row.totalExp - DATA.player.exp
end

function overworld.onConfirm(type_name, id, sub_key, func)
    local key = nil
    local callback = sub_key

    if (func) then
        key = sub_key
        callback = func
    end

    if (type(callback) ~= "function") then
        error("overworld.onConfirm: callback must be a function")
    end

    local can_interact = overworld.getInteractResult(type_name, id)
    if (key) then
        can_interact = can_interact and overworld.getInteractResult(type_name, id, key)
    end

    if (can_interact and Controller.GetState("confirm") == 1) then
        callback()
    end
end

function overworld.SetMusic(mpath)
    if (not Audio.FindMusic(mpath)) then
        local _, inst = Audio.PlayMusic(mpath)
        overworld.inst = inst
    end
end

local function interactionBlocked()
    return dialog_just_closed or (not Char.controlling) or (Char.cutscene == true)
end

--- Interaction results for the object the player is touching. `id` nil matches
--- every object of `obj_type`; `extra_key` nil/number matches by id, a string
--- matches by that property's value. Touching is enough - there is NO facing
--- requirement. A legacy 4th `require_facing` argument is ignored.
---@param obj_type string
---@param id number | string | nil
---@param extra_key string | number | nil
---@return boolean | any
function overworld.getInteractResult(obj_type, id, extra_key)
    if (interactionBlocked()) then return false end

    local interactions = overworld.map.world.interactions
    if (not interactions) then return false end
    if (not interactions.current_object) then return false end

    local final_type = interactions.current_object
    if (final_type ~= obj_type) then return false end

    if (id == nil) then
        return true
    end

    if (not extra_key or type(extra_key) == "number") then
        return (interactions.current_id == id)
    end

    local obj = interactions.current_obj
    if (not obj or not obj.properties) then return false end
    local value = obj.properties[extra_key]
    if (value == id) then
        return value
    end
    return false
end

--- Like getInteractResult, but checks EVERY object being touched at once, so
--- overlapping triggers do not overwrite each other.
---@param obj_type string
---@param id number | string | nil
---@param extra_key string | number | nil
---@param respect_lock boolean|nil Apply the same dialog/controlling gate as getInteractResult.
---@return boolean
function overworld.getTouchResult(obj_type, id, extra_key, respect_lock)
    if (respect_lock and interactionBlocked()) then return false end

    local interactions = overworld.map.world.interactions
    if (not interactions) then return false end

    local touching = interactions.touching or {}
    for _, t in ipairs(touching) do
        if (t.type == obj_type) then
            if (id == nil) then
                return true
            end

            if (not extra_key or type(extra_key) == "number") then
                if (t.id == id) then
                    return true
                end
            else
                local obj = t.object
                if (obj and obj.properties and obj.properties[extra_key] == id) then
                    return true
                end
            end
        end
    end
    return false
end

--- Drop every registered interaction. `Init` calls it so a re-entered scene does
--- not keep the previous registrations.
function overworld.ClearInteracts()
    overworld.interacts = {}
end

--- Register a scene interaction instead of writing an `if getInteractResult` branch.
--- Modes: `"confirm"` (default) needs the confirm key, `"touch"` fires on contact,
--- `"once"` fires on the first contact only, `"confirm_once"` needs one confirm.
--- The callback receives the registration table.
---@param type_name string
---@param id number|string|nil
---@param sub_key string|number|function|nil
---@param callback function|string|nil
---@param mode string|nil
---@return table
function overworld.RegisterInteract(type_name, id, sub_key, callback, mode)
    if (type(callback) ~= "function") then
        if (type(sub_key) == "function") then
            mode = (type(callback) == "string") and callback or mode
            callback = sub_key
            sub_key = nil
        else
            error("overworld.RegisterInteract: callback must be a function")
        end
    end

    mode = mode or "confirm"
    if (mode ~= "confirm" and mode ~= "touch" and mode ~= "once" and mode ~= "confirm_once") then
        print("[Overworld] WARNING: unknown interaction mode '" .. tostring(mode) ..
            "'; using 'confirm'.")
        mode = "confirm"
    end

    local entry = {
        type_name = type_name,
        id = id,
        key = sub_key,
        callback = callback,
        mode = mode,
        touch = (mode == "touch" or mode == "once"),
        once = (mode == "once" or mode == "confirm_once"),
        _fired = false,
        _removed = false,
    }
    table.insert(overworld.interacts, entry)
    return entry
end

--- Remove a registration returned by RegisterInteract. Safe to call twice.
---@param entry table
---@return boolean
function overworld.UnregisterInteract(entry)
    entry._removed = true
    for i = #overworld.interacts, 1, -1 do
        if (overworld.interacts[i] == entry) then
            table.remove(overworld.interacts, i)
            return true
        end
    end
    return false
end

--- Run every registration this frame. A callback that opens a dialog flips
--- `Char.controlling`, which makes the remaining gated checks fail naturally.
local function processInteracts()
    if (not Char.controlling or Char.cutscene == true) then return end

    local snapshot = {}
    for i = 1, #overworld.interacts do
        snapshot[i] = overworld.interacts[i]
    end

    for i = 1, #snapshot do
        local entry = snapshot[i]
        if (not entry._removed) then
            local hit
            if (entry.touch) then
                hit = overworld.getTouchResult(entry.type_name, entry.id, entry.key, true)
            else
                hit = overworld.getInteractResult(entry.type_name, entry.id, entry.key)
            end

            if (hit and (entry.touch or Controller.GetState("confirm") == 1)) then
                if (not (entry.once and entry._fired)) then
                    entry._fired = true
                    local ok, message = pcall(entry.callback, entry)
                    if (not ok) then
                        print("[Overworld] ERROR: interaction callback failed: " .. tostring(message))
                    end
                end
            end
        end
    end
end

--- Find a placed object on the current map and return its runtime table.
--- Searches the global object registry, so the object only has to be placed;
--- matching works like getInteractResult.
---@param obj_type string
---@param id number | string | nil
---@param extra_key string | number | nil
---@return table | nil
function overworld.FindObject(obj_type, id, extra_key)
    local objects = overworld.map.objects
    if (not objects) then return nil end

    local list = objects[obj_type .. "s"] or objects[obj_type]
    if (not list) then return nil end

    for _, obj in ipairs(list) do
        if (id == nil) then
            return obj
        end

        if (not extra_key or type(extra_key) == "number") then
            if (obj.id == id) then
                return obj
            end
        else
            if (obj.properties and obj.properties[extra_key] == id) then
                return obj
            end
        end
    end
    return nil
end

--- Check whether a dialog may open under the current player locks. A running
--- `"sequence"` lock alone does not block a dialog so a scripted cutscene can
--- open one from inside a sequence step.
---@return boolean
local function canOpenDialog()
    if (Char.IsLocked("dialog") or Char.IsLocked("transition")) then return false end
    if (Char.controlling) then return true end
    local locks = Char.GetLocks()
    if (#locks == 0) then return false end
    for i = 1, #locks do
        if (locks[i] ~= "sequence") then return false end
    end
    return true
end

--- Check whether a scene change is allowed right now. The transition lock is
--- the only lock that blocks it; a scripted sequence may switch scenes itself.
---@return boolean
local function canChangeScene()
    if (Char.controlling) then return true end
    local locks = Char.GetLocks()
    if (#locks == 0) then return false end
    for i = 1, #locks do
        if (locks[i] ~= "sequence") then return false end
    end
    return true
end

function overworld.dialogNew(texts, position)
    if (not canOpenDialog()) then return end
    Char.Lock("dialog")
    if (Char.collision.body) then
        Char.collision.body:setLinearVelocity(0, 0)
    end
    dialog_just_closed = false
    dialog_lock_pending = false
    local pos = position
    if (pos ~= "up" and pos ~= "down") then
        pos = overworld.ResolveUIPosition()
    end
    local y = (pos == "up") and overworld.FlipY(400) or 400

    local _x, _y = GetRelativePos(320, y)
    local dialog = {
        block = SpawnBlock(_x, _y, 590, 140, 5),
        _open = true,
        _callbacks = {},
    }
    dialog.block.white.color = Global.GetVariable("MainColor")
    local _text = Typers.EText.New(texts, {GetRelativePos(50, y - 55)}, "GUI")
    _text._onComplete = function ()
        if (not dialog._open) then return end
        dialog._open = false
        dialog.block:Destroy()
        Char.Unlock("dialog")
        dialog_just_closed = true
        dialog_lock_pending = true
        local callbacks = dialog._callbacks
        dialog._callbacks = {}
        for i = 1, #callbacks do
            local ok, err = pcall(callbacks[i], dialog)
            if (not ok) then
                print("[Overworld] ERROR: dialog callback failed: " .. tostring(err))
            end
        end
    end
    dialog.text = _text

    --- Pause typewriter input and typing while the current line stays visible.
    ---@return table self
    function dialog:PauseTypewriter()
        _text:Pause()
        return dialog
    end

    --- Resume the typewriter after `PauseTypewriter`.
    ---@return table self
    function dialog:ResumeTypewriter()
        _text:Resume()
        return dialog
    end

    --- Register a callback fired once when the dialog finishes or is closed.
    ---@param fn function
    ---@return table self
    function dialog:OnComplete(fn)
        if (type(fn) ~= "function") then return dialog end
        if (dialog._open) then
            table.insert(dialog._callbacks, fn)
        else
            local ok, err = pcall(fn, dialog)
            if (not ok) then
                print("[Overworld] ERROR: dialog callback failed: " .. tostring(err))
            end
        end
        return dialog
    end

    --- Close the dialog immediately; its completion callbacks still run once.
    ---@return table self
    function dialog:Close()
        if (not dialog._open) then return dialog end
        _text:Destroy()
        return dialog
    end

    --- Whether the dialog is still open.
    ---@return boolean
    function dialog:IsOpen()
        return dialog._open == true
    end

    return dialog
end

function overworld.ChangeScene(scene, mark, direction, opts)
    if (type(direction) == "table" and opts == nil) then
        opts = direction
        direction = nil
    end
    if (not canChangeScene()) then
        print("[Overworld] WARNING: ChangeScene('" .. tostring(scene) ..
            "') ignored while the player is not controllable.")
        return false
    end

    Char.Lock("transition")
    overworld._leaving = true
    overworld.target_scene = scene

    DATA.room = Scenes.name_current
    DATA.marker = (mark or 1)
    DATA.direction = direction
    DATA.savedpos = false
    Global.SetVariable("OVERWORLD_NOBODYCAME", false)
    Global.SetVariable("OVERWORLD_CARRY", (opts and opts.carry) or nil)
    if (Char.ClearSequences) then
        Char.ClearSequences()
    end
    return true
end

--- Take one transient value handed over by the previous `ChangeScene` call.
--- Each key is returned once and then removed.
---@param name string
---@return any
function overworld.TakeCarry(name)
    if (type(name) ~= "string" or name == "") then return nil end
    local carry = Global.GetVariable("OVERWORLD_CARRY")
    if (type(carry) ~= "table") then return nil end
    local value = carry[name]
    carry[name] = nil
    return value
end

function overworld.SaveInteract(texts, location, position, direction)
    DATA.player.hp = math.max(DATA.player.hp, DATA.player.maxhp)
    Audio.PlaySound("snd_heal.wav")
    local dialog = overworld.dialogNew(texts)
    if (not dialog) then return end

    dialog:OnComplete(function ()
        Save.Show()
    end)

    DATA.room = Scenes.name_current
    DATA.room_name = (location or "Unknown place")
    DATA.position = position
    DATA.direction = direction
    DATA.savedpos = true
end

function overworld.ChestInteract(chest)
    local _chest = chest
    if (chest == nil or chest == "") then
        _chest = "chest"
    end

    Chest.Show(_chest)
end

function overworld.InitEncounter(flag, start, range, amount)
    overworld._encounter_flag = flag
    if (flag) then FLAG[flag] = FLAG[flag] or 0 end
    Step.Init(flag, start, range, amount)
    Global.SetVariable("FLAG_KILLING_COUNTER", flag)
end

--- Name of the flag that counts kills for the current encounter setup.
--- Returns nil before InitEncounter.
---@return string|nil
function overworld.GetEncounterFlag()
    return overworld._encounter_flag
end

function overworld.SetBattleScene(scene, game)
    Global.SetVariable("OVERWORLD_ENCOUNTER_BATTLE", {scene, game})
end

--- Start an encounter sequence on the overworld and lock the player.
---@param type string|nil Sequence name: "default" pops the exclamation mark then flashes, "direct" starts from the flashing phase.
function overworld.Encounter(type)
    local seq = (type or "default")
    if (seq ~= "default" and seq ~= "direct") then
        print("[Overworld] WARNING: encounter type '" .. tostring(seq) ..
            "' has no built-in sequence; only 'default' and 'direct' are implemented.")
        return
    end

    Char.Lock("encounter")
    if (Char.ClearSequences) then
        Char.ClearSequences()
    end
    overworld._enc._init = true
    overworld._enc._type = seq
    overworld._enc._spawned = false
    overworld._enc.time = (seq == "direct") and 59 or 0

    if (overworld._enc._sprites) then
        for i = #overworld._enc._sprites, 1, -1 do
            local s = overworld._enc._sprites[i]
            if (s and s.Destroy) then s:Destroy() end
        end
        overworld._enc._sprites = nil
    end

    if (seq == "default") then
        Audio.PlaySound("snd_encounter.wav")
    end
end

function overworld.Update(dt)
    DATA.time = DATA.time + dt

    if (not dialog_lock_pending) then
        dialog_just_closed = false
    end
    dialog_lock_pending = false

    overworld.stat.Update(dt)
    overworld.map.Update(dt)

    Save.Update()
    Chest.Update()
    Step.Update()

    if (overworld._enc._init) then
        if (overworld._enc._type == "default" or overworld._enc._type == "direct") then
            if (not overworld._enc._spawned) then
                overworld._enc._spawned = true
                local exc = nil
                if (overworld._enc._type == "default") then
                    exc = Sprites.CreateSprite("Overworld/spr_exc.png", "GUI")
                    exc:MoveTo(Char.currentSprite.x, Char.currentSprite.y - 40)
                    exc:Scale(2, 2)
                    if (DATA.player.lv >= 10) then
                        exc:Set("Overworld/spr_exc_f.png")
                    end
                end

                local blink_out = Sprites.CreateSprite("px.png", "TOP")
                blink_out:Scale(1500, 1500)
                blink_out:MoveTo(Char.currentSprite:GetPosition())
                blink_out.color = {0, 0, 0}
                blink_out.alpha = 0

                local heart = Sprites.CreateSprite("Soul Library Sprites/spr_default_heart.png", "TOP")
                heart.alpha = 0
                heart.color = {1, 0, 0}
                overworld._enc._sprites = {}
                if (exc) then table.insert(overworld._enc._sprites, exc) end
                table.insert(overworld._enc._sprites, blink_out)
                table.insert(overworld._enc._sprites, heart)
                heart.Step = function (self)
                    local time = overworld._enc.time
                    if (time >= 60 and time % 5 == 0 and time <= 90) then
                        if (exc) then exc.alpha = 0 end
                        blink_out.alpha = 1 - blink_out.alpha
                        heart.alpha = 1 - heart.alpha
                        heart:MoveTo(Char.currentSprite:GetPosition())
                        if (blink_out.alpha == 1) then
                            Audio.PlaySound("snd_tong.wav")
                        end
                    end
                    if (time == 90) then
                        Audio.PlaySound("snd_encounter_fall.wav")
                        Tween.CreateTween(
                            function (value)
                                self.x = value
                            end,
                            "Linear", "", self.x, Camera.x - 320 + 87 - 39, 30
                        )
                        Tween.CreateTween(
                            function (value)
                                self.y = value
                            end,
                            "Linear", "", self.y, Camera.y - 240 + 453, 30
                        )
                    elseif (time == 130) then
                        DATA.savedpos = true
                        DATA.position = {
                            Char.currentSprite.x,
                            Char.currentSprite.y + 20,
                        }
                        DATA.direction = Char.direction

                        local _bdata = Global.GetVariable("OVERWORLD_ENCOUNTER_BATTLE")[1]
                        Scenes.switchTo(_bdata)
                    end
                end
            end
        end

        overworld._enc.time = overworld._enc.time + 1
    end

    processInteracts()
end

local blacktop = Sprites.CreateSprite("px.png", "TOP")
blacktop:Scale(2000, 2000)
blacktop.color = {0, 0, 0}
blacktop:MoveTo(DATA.position[1], DATA.position[2])
blacktop._decay = true
blacktop.Step = function (self)
    if (Char.currentSprite) then
        self:MoveTo(Char.currentSprite.x, Char.currentSprite.y)
    end
    if (self._decay) then
        self.alpha = self.alpha - 0.05
        if (overworld._leaving) then
            self._decay = false
        end
        if (self.alpha <= 0) then
            self._decay = false
        end
    else
        if (self.alpha >= 1) then
            self._decay = true
        end
    end

    if (overworld._leaving) then
        self.alpha = self.alpha + 0.05

        if (self.alpha >= 1) then
            Scenes.switchTo(overworld.target_scene)
        end
    end
end

--- Return one of Overworld's own Layers-system layers by name.
---@param name string Layer name such as "Player" or "GUI".
---@return table|nil
function overworld.GetLayer(name)
    return Layers.get_layer(name)
end

--- Return every Overworld Layers-system layer sorted by layer value.
---@return table[]
function overworld.GetLayers()
    return Layers.get_layers()
end

--- Return one Tiled layer of the current map by name or 1-based index.
---@param name string|integer Layer name or index from STI.
---@return table|nil
function overworld.GetMapLayer(name)
    return overworld.map.GetTiledLayer(name)
end

--- Return every Tiled layer of the current map in draw order.
---@return table[]
function overworld.GetMapLayers()
    return overworld.map.GetTiledLayers()
end

function overworld.Draw()
end

function overworld.Clear()
    Map.Destroy()
    Camera:unBounds()

    if (not overworld._leaving) then
        Global.SetVariable("OVERWORLD_CARRY", nil)
    end

    ClearModuleTree("Scripts.Libraries.Overworld")

    Camera:reset()
    dialog_just_closed = false
    overworld.ClearInteracts()
end

return overworld
