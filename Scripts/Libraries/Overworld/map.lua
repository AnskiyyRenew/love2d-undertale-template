local path = (...):match("(.-)[^%.]+$")
local world = require(path .. "world")
local char = require(path .. "char")
local pushable = require(path .. "pushable")

local map = {
    current = "",
    char = char,
    _initialized = false,
    world = world,

    _debug_drawed = false,
    objects = {
        marks = {},
        triggers = {},
        walls = {},
        saves = {},
        signs = {},
        warps = {},
        chests = {},
        push_barriers = {},

        unknowns = {}
    },
    debug_objects = {},
}
local debug_attris = {
    marks = {{0.5, 1, 1}, 45},
    triggers = {{0.3, 1, 0.3}, 0},
    walls = {{1, 0.3, 0.3}, 0},
    saves = {{1, 1, 0}, 45},
    signs = {{0.4, 0, 1}, 0},
    warps = {{1, 0, 1}, 0},
    chests = {{1, 0.5, 0}, 0},
    push_barriers = {{1, 0.65, 0.1}, 0},
    unknowns = {{0.5, 0, 0}, 0}
}
local obj_sprites = {}
local sti = ImportFile("STI")

pushable.add_sprite = function (sprite)
    table.insert(obj_sprites, sprite)
end

pushable.remove_sprite = function (sprite)
    for i = #obj_sprites, 1, -1 do
        if (obj_sprites[i] == sprite) then
            table.remove(obj_sprites, i)
            return
        end
    end
end

--- Rotate a point around the origin by the given angle.
---@param px number
---@param py number
---@param angle number Radians.
---@return number
---@return number
local function rotatePoint(px, py, angle)
    local ca = math.cos(angle)
    local sa = math.sin(angle)
    return px * ca - py * sa, px * sa + py * ca
end

local layerHandlers = {}

--- Register a handler for a custom Tiled object layer. The handler receives the
--- STI layer, exactly like the built-in handlers. Call this before `Overworld.Init`
--- so the layer is already known when the map is scanned.
---@param layer_name string
---@param handler function
---@param color table|nil Debug color, {r, g, b}.
---@param angle number|nil Debug rectangle rotation in degrees.
---@return table bucket Runtime object list for this layer.
function map.RegisterLayerHandler(layer_name, handler, color, angle)
    if (type(layer_name) ~= "string" or type(handler) ~= "function") then
        error("map.RegisterLayerHandler expects (layer_name, handler)")
    end

    layerHandlers[layer_name] = handler
    map.objects[layer_name] = map.objects[layer_name] or {}
    debug_attris[layer_name] = debug_attris[layer_name] or {color or {0.5, 0.5, 0.5}, angle or 0}
    return map.objects[layer_name]
end

function layerHandlers.triggers(layer)
    local objects = map.objects.triggers

    for _, obj in ipairs(layer.objects) do
        local id = obj.properties.id

        local body = SE.physics.newBody(
            world.physics_world,
            (obj.x + obj.width / 2) * 2,
            (obj.y + obj.height / 2) * 2,
            "kinematic"
        )

        local shape = SE.physics.newRectangleShape(body, obj.width * 2, obj.height * 2)
        shape:setDensity(1)
        shape:setSensor(true)

        local entry = {
            x = obj.x * 2,
            y = obj.y * 2,
            width = obj.width * 2,
            height = obj.height * 2,
            id = id,
            triggered = 0,
            properties = obj.properties,
            body = body,
            fixture = shape,
        }

        shape:setUserData({ type = "trigger", id = id, object = entry })

        table.insert(objects, entry)
    end
end

function layerHandlers.marks(layer)
    local objects = map.objects.marks

    for _, obj in ipairs(layer.objects) do
        local id = obj.properties.id

        table.insert(objects, {
            x = (obj.x) * 2,
            y = (obj.y) * 2,
            direction = obj.properties.direction,
            id = id,
            properties = obj.properties,
        })
    end
end

function layerHandlers.chests(layer)
    local objects = map.objects.chests

    for _, obj in ipairs(layer.objects) do
        local sprite = Sprites.CreateSprite("Scene/Everywhere/spr_chestbox_0.png", "BelowPlayer")
        sprite:MoveTo(
            (obj.x + obj.width / 2 ) * 2,
            (obj.y + obj.height / 2) * 2
        )
        sprite:Scale(2, 2)
        table.insert(obj_sprites, sprite)

        local id = obj.properties.id
        local body = SE.physics.newBody(world.physics_world,
            (obj.x + obj.width / 2 ) * 2,
            (obj.y + obj.height / 2) * 2 + 10,
            "kinematic"
        )

        local shape = SE.physics.newRectangleShape(body, sprite.width * 2, sprite.height / 2 * 2)
        shape:setDensity(1)

        local entry = {
            x = (obj.x + obj.width/2) * 2,
            y = (obj.y + obj.height/2) * 2,
            width = obj.width * 2,
            height = obj.height * 2,
            id = id,
            give = (obj.properties.give or false),
            properties = obj.properties,
            body = body,
            fixture = shape,
            sprite = sprite,
        }

        shape:setUserData({type = "chest", object = entry, id = id})
        table.insert(objects, entry)
    end
end

function layerHandlers.warps(layer)
    local objects = map.objects.warps

    for _, obj in ipairs(layer.objects) do
        local body = SE.physics.newBody(world.physics_world,
            (obj.x + obj.width/2) * 2,
            (obj.y + obj.height/2) * 2,
            "kinematic")
        local shape = SE.physics.newRectangleShape(body, obj.width * 2, obj.height * 2)
        shape:setDensity(1)
        shape:setSensor(true)

        local entry = {
            x = (obj.x) * 2,
            y = (obj.y) * 2,
            width = obj.width * 2,
            height = obj.height * 2,
            id = obj.properties.id,
            properties = obj.properties,
            body = body,
            fixture = shape,
        }

        shape:setUserData({type = "warp", object = entry, id = entry.id})
        table.insert(objects, entry)
    end
end

--- Whether a Tiled object is a bare point rather than a shape.
---@param obj table Raw Tiled object.
---@return boolean
local function is_point_object(obj)
    if (obj.shape == "point") then return true end
    if (obj.polygon or obj.ellipse or obj.circle) then return false end
    return ((obj.width or 0) <= 0) and ((obj.height or 0) <= 0)
end

--- Build one static solid runtime object (entry, body and fixture) from a Tiled
--- object. A point expands to the axis-aligned tile cell it falls in.
---@param obj table Raw Tiled object.
---@param obj_type string Fixture user data type, "wall" or "push_barrier".
---@return table entry
local function build_static_entry(obj, obj_type)
    local scale = 2
    local wall_friction = 0.01
    local props = obj.properties or {}
    local id = props.id
    local angle = math.rad(obj.rotation or 0)

    local entry = {
        x = (obj.x or 0) * scale,
        y = (obj.y or 0) * scale,
        width = (obj.width or 0) * scale,
        height = (obj.height or 0) * scale,
        id = id,
        properties = props,
        solid_shape = "rect",
    }

    local body
    local shape

    if (obj.polygon and #obj.polygon >= 3) then
        local first = obj.polygon[1]
        body = SE.physics.newBody(world.physics_world, first.x * scale, first.y * scale, "static")
        local verts = {}
        for _, p in ipairs(obj.polygon) do
            table.insert(verts, (p.x - first.x) * scale)
            table.insert(verts, (p.y - first.y) * scale)
        end
        shape = SE.physics.newPolygonShape(body, verts)
        shape:setDensity(1)
        shape:setFriction(wall_friction)
        entry.solid_shape = "polygon"
    elseif (obj.ellipse or obj.circle) then
        local w = obj.width or (obj.radius and obj.radius * 2) or 0
        local h = obj.height or (obj.radius and obj.radius * 2) or 0
        local radius = math.min(w, h) / 2
        local cx, cy = w / 2, h / 2
        local rcx, rcy = rotatePoint(cx, cy, angle)
        body = SE.physics.newBody(
            world.physics_world,
            ((obj.x or 0) + rcx) * scale,
            ((obj.y or 0) + rcy) * scale,
            "static"
        )
        body:setAngle(angle)
        shape = SE.physics.newCircleShape(body, radius * scale)
        shape:setDensity(1)
        shape:setFriction(wall_friction)
        entry.x = (obj.x or 0) * scale
        entry.y = (obj.y or 0) * scale
        entry.width = w * scale
        entry.height = h * scale
        entry.solid_shape = "ellipse"
    else
        local px, py = obj.x or 0, obj.y or 0
        local w, h = obj.width or 0, obj.height or 0
        local rotation = angle
        if (is_point_object(obj)) then
            local tw = (map._map and map._map.tilewidth) or 20
            local th = (map._map and map._map.tileheight) or 20
            px = math.floor(px / tw) * tw
            py = math.floor(py / th) * th
            w, h = tw, th
            rotation = 0
        end
        local cx, cy = w / 2, h / 2
        local rcx, rcy = rotatePoint(cx, cy, rotation)
        body = SE.physics.newBody(world.physics_world, (px + rcx) * scale, (py + rcy) * scale, "static")
        body:setAngle(rotation)
        shape = SE.physics.newRectangleShape(body, w * scale, h * scale)
        shape:setDensity(1)
        shape:setFriction(wall_friction)
        entry.x = px * scale
        entry.y = py * scale
        entry.width = w * scale
        entry.height = h * scale
    end

    entry.body = body
    entry.fixture = shape
    shape:setUserData({ type = obj_type, id = id, object = entry })
    return entry
end

function layerHandlers.walls(layer)
    local objects = map.objects.walls

    for _, obj in ipairs(layer.objects) do
        table.insert(objects, build_static_entry(obj, "wall"))
    end
end

--- Invisible regions that stop pushable blocks only; the player walks through.
function layerHandlers.push_barriers(layer)
    local objects = map.objects.push_barriers

    for _, obj in ipairs(layer.objects) do
        if (is_point_object(obj)) then
            print("[Overworld] WARNING: push_barriers ignores point objects; draw a shape instead.")
        else
            local entry = build_static_entry(obj, "push_barrier")
            entry.fixture:setFilterData(pushable.CATEGORY_BARRIER, pushable.MASK_BARRIER, 0)
            table.insert(objects, entry)
        end
    end
end

function layerHandlers.signs(layer)
    local objects = map.objects.signs

    for _, obj in ipairs(layer.objects) do
        local sprite = Sprites.CreateSprite("Scene/Everywhere/spr_sign.png", "BelowPlayer")
        sprite:MoveTo(
            (obj.x + obj.width/2) * 2,
            (obj.y + obj.height/2) * 2
        )
        sprite:Scale(2, 2)
        table.insert(obj_sprites, sprite)

        local id = (obj.properties.id or #objects + 1)
        local body = SE.physics.newBody(world.physics_world,
            (obj.x + obj.width/2) * 2,
            (obj.y + obj.height/2) * 2 + 10,
            "kinematic")

        local shape = SE.physics.newRectangleShape(body, sprite.width * 2, sprite.height / 2 * 2)
        shape:setDensity(1)

        local entry = {
            x = (obj.x + obj.width/2) * 2,
            y = (obj.y + obj.height/2) * 2,
            width = obj.width * 2,
            height = obj.height * 2,
            id = id,
            triggered = 0,
            properties = obj.properties,
            body = body,
            fixture = shape,
            sprite = sprite,
        }

        shape:setUserData({type = "sign", object = entry, id = id})
        table.insert(objects, entry)
    end
end

function layerHandlers.saves(layer)
    local objects = map.objects.saves

    for _, obj in ipairs(layer.objects) do
        local sprite = Sprites.CreateSprite("Scene/Everywhere/spr_savepoint_0.png", "BelowPlayer")
        sprite:SetAnimation({
            "Scene/Everywhere/spr_savepoint_1.png",
            "Scene/Everywhere/spr_savepoint_0.png"
        }, 0.2)
        sprite:MoveTo(
            (obj.x + obj.width/2) * 2,
            (obj.y + obj.height/2) * 2
        )
        sprite:Scale(2, 2)
        table.insert(obj_sprites, sprite)

        local id = (obj.properties.id or #objects + 1)
        local body = SE.physics.newBody(world.physics_world,
            (obj.x + obj.width/2) * 2,
            (obj.y + obj.height/2) * 2 + 10,
            "kinematic")

        local shape = SE.physics.newRectangleShape(body, sprite.width * 2, sprite.height / 2 * 2)
        shape:setDensity(1)

        local entry = {
            x = (obj.x + obj.width/2) * 2,
            y = (obj.y + obj.height/2) * 2,
            width = obj.width * 2,
            height = obj.height * 2,
            id = id,
            room = obj.properties.room,
            triggered = 0,
            position = {obj.properties.x, obj.properties.y},
            properties = obj.properties,
            body = body,
            fixture = shape,
            sprite = sprite,
        }

        shape:setUserData({type = "save", object = entry, id = id})
        table.insert(objects, entry)
    end
end

--- Stamp the layer name, the default enabled state and the object methods onto
--- the entries a handler produced. Custom handlers get this for free as long as
--- they push into the bucket `RegisterLayerHandler` returned.
---@param bucket table|nil
---@param layer_name string
local function tag_layer_entries(bucket, layer_name)
    if (not bucket) then return end

    for _, entry in ipairs(bucket) do
        map.PrepareObject(entry, layer_name)
    end
end

local function scan_layers(_map)
    for _, layer in ipairs(_map.layers) do
        if (layer.type == "objectgroup") then
            local debug_list = map.debug_objects[layer.name]
            if (not debug_list) then
                debug_list = {}
                map.debug_objects[layer.name] = debug_list
            end
            for _, obj in ipairs(layer.objects) do
                table.insert(debug_list, obj)
            end

            local handler = layerHandlers[layer.name]
            if (handler) then
                handler(layer)
                tag_layer_entries(map.objects[layer.name], layer.name)
            end
        end
    end
end

--- Flatten a Tiled vertex list into the array `love.graphics` expects.
---@param vertices table[] Entries with `x` / `y` fields.
---@return number[]
local function flatten_vertices(vertices)
    local points = {}
    for _, p in ipairs(vertices) do
        table.insert(points, p.x)
        table.insert(points, p.y)
    end
    return points
end

--- Draw one raw Tiled object the way `layerHandlers` turns it into a fixture.
--- STI bakes the layer offset and the rotation into `polygon` / `polyline` while
--- loading, so those arrive in map space; rectangles and ellipses keep their
--- origin and get placed on their rotated bounding-box centre.
---@param obj table Raw Tiled object.
---@param color number[] RGB, 0-1.
---@param base_angle number Extra degrees added to the object rotation.
local function draw_object_debug(obj, color, base_angle)
    local x, y = obj.x or 0, obj.y or 0
    local w = obj.width or ((obj.radius and obj.radius * 2) or 0)
    local h = obj.height or ((obj.radius and obj.radius * 2) or 0)
    local angle = math.rad((base_angle or 0) + (obj.rotation or 0))
    local r, g, b = color[1], color[2], color[3]

    SE.graphics.push()

    if (obj.polygon and #obj.polygon >= 3) then
        local points = flatten_vertices(obj.polygon)
        SE.graphics.setColor(r, g, b, 0.25)
        SE.graphics.polygon("fill", points)
        SE.graphics.setColor(r, g, b, 1)
        SE.graphics.polygon("line", points)
    elseif (obj.polyline and #obj.polyline >= 2) then
        SE.graphics.setColor(r, g, b, 1)
        SE.graphics.line(flatten_vertices(obj.polyline))
    elseif (obj.ellipse or obj.circle) then
        local cx, cy = rotatePoint(w * 0.5, h * 0.5, angle)
        local radius = math.min(w, h) * 0.5
        SE.graphics.translate(x + cx, y + cy)
        SE.graphics.setColor(r, g, b, 0.25)
        SE.graphics.circle("fill", 0, 0, radius)
        SE.graphics.setColor(r, g, b, 1)
        SE.graphics.circle("line", 0, 0, radius)
    elseif (obj.shape == "point" or (w <= 0 and h <= 0)) then
        local s = 4
        SE.graphics.translate(x, y)
        SE.graphics.setColor(r, g, b, 1)
        SE.graphics.line(-s, 0, s, 0)
        SE.graphics.line(0, -s, 0, s)
    else
        local cx, cy = rotatePoint(w * 0.5, h * 0.5, angle)
        SE.graphics.translate(x + cx, y + cy)
        SE.graphics.rotate(angle)
        SE.graphics.setColor(r, g, b, 0.25)
        SE.graphics.rectangle("fill", -w * 0.5, -h * 0.5, w, h)
        SE.graphics.setColor(r, g, b, 1)
        SE.graphics.rectangle("line", -w * 0.5, -h * 0.5, w, h)
    end

    SE.graphics.pop()
end

local function debug_drawer()
    if (map._debug and not map._debug_drawed) then
        map._debugger = Layers.add_external(function ()
            SE.graphics.push()
            SE.graphics.origin()
            SE.graphics.scale(2, 2)
            SE.graphics.translate(math.floor((320 - Camera.x) / 2), math.floor((240 - Camera.y) / 2))

            for name, objects in pairs(map.debug_objects) do
                local attrs = debug_attris[name] or debug_attris.unknowns
                for _, obj in ipairs(objects) do
                    draw_object_debug(obj, attrs[1], attrs[2] or 0)
                end
            end

            SE.graphics.pop()

            local mx, my = Keyboard.GetMousePosition()
            SE.graphics.setColor(1, 1, 1, 0.5)
            SE.graphics.rectangle(
                "line",
                mx - CANVAS_WIDTH * 0.5,
                my - CANVAS_HEIGHT * 0.5,
                CANVAS_WIDTH,
                CANVAS_HEIGHT
            )
        end, "DEBUG")
        map._debug_drawed = true
    end
end

local function debug_keyboards()
    if (Keyboard.GetState("space") ~= 1) then return end

    local wx, wy = Keyboard.GetMousePosition()
    char.Teleport(wx, wy)

    if (char.currentSprite) then
        Camera:setPosition(char.currentSprite.x, char.currentSprite.y)
    end
end

---Destroy every physics body owned by the map objects.
---@param objects table
local function resetObjects(objects)
    for k, v in pairs(objects) do
        if (type(v) == "table") then
            for i = #v, 1, -1 do
                local obj = v[i]
                if (obj and obj.body and not obj.body:isDestroyed()) then
                    obj.body:destroy()
                end
                v[i] = nil
            end
        end
    end
end

local object_methods = {}
local object_meta = {__index = object_methods}

--- Apply an enabled state to one runtime object: the body leaves or rejoins the
--- simulation and the sprite is hidden or shown. Both are kept, so the state can
--- be flipped back at any time. Safe to call repeatedly.
---@param entry table
---@param enabled boolean
local function applyEnabled(entry, enabled)
    enabled = (enabled ~= false)
    entry.enabled = enabled

    local body = entry.body
    if (body and not body:isDestroyed()) then
        body:setActive(enabled)
    end

    local sprite = entry.sprite
    if (sprite) then
        sprite.visible = enabled
    end
end

--- Turn the object on or off. A disabled wall stops blocking, a disabled
--- trigger / warp / sign / save / chest stops firing interactions, and a
--- sprite-backed object hides. Nothing is destroyed, so the same object can be
--- switched back any number of times.
---@param enabled boolean
---@return table self
function object_methods:SetEnabled(enabled)
    applyEnabled(self, enabled)
    return self
end

---@return boolean
function object_methods:IsEnabled()
    return (self.enabled ~= false)
end

---@return table self
function object_methods:Enable()
    return self:SetEnabled(true)
end

---@return table self
function object_methods:Disable()
    return self:SetEnabled(false)
end

--- Turn a wall into a pushable block, or back into a plain static wall.
---@param enabled boolean
---@param opts table|nil `sprite`, `dirs`, `step`, `duration`, `hold`, `can_push`, `can_enter`, `on_push`, `on_arrive`, `on_blocked`, `on_bump`.
---@return table self
function object_methods:SetPushable(enabled, opts)
    if (enabled == false) then
        pushable.Disable(self)
    else
        local unit = ((map._map and map._map.tilewidth) or 20) * 2
        pushable.Enable(self, opts, unit)
    end
    return self
end

--- Whether this object is currently a pushable block.
---@return boolean
function object_methods:IsPushable()
    return pushable.IsPushable(self)
end

--- Whether this block is sliding between cells right now.
---@return boolean
function object_methods:IsMoving()
    return pushable.IsMoving(self)
end

--- Slide a pushable block from script, ignoring `can_push` and `dirs`.
---@param dir string `"up"`, `"down"`, `"left"` or `"right"`.
---@param cells integer|nil Cells to slide, one when omitted.
---@return boolean started
function object_methods:Push(dir, cells)
    return pushable.Push(self, dir, cells)
end

--- Grid cell of the object's top-left corner.
---@return integer
---@return integer
function object_methods:GetCell()
    return pushable.GetCell(self)
end

--- Whether the block sits on a trigger rect or covers a mark point.
---@param target table Runtime object such as a trigger, mark or wall entry.
---@return boolean
function object_methods:IsOn(target)
    return pushable.IsOn(self, target)
end

--- Give one runtime object its type name, its default state and the object
--- methods. Every entry a layer handler produces goes through here; a custom
--- handler that builds entries outside the usual bucket can call it itself.
---@param entry table
---@param layer_name string
---@return table entry
function map.PrepareObject(entry, layer_name)
    if (entry.obj_type == nil) then
        entry.obj_type = layer_name
    end
    if (entry.enabled == nil) then
        entry.enabled = true
    end
    if (getmetatable(entry) == nil) then
        setmetatable(entry, object_meta)
    end

    return entry
end

---Resolve the facing on spawn: code-written `DATA.direction` first, then the
---mark's Tiled direction, then "down".
---@param mark table|nil
---@return string
local function resolve_direction(mark)
    return DATA.direction or (mark and mark.direction) or "down"
end

--- Return one Tiled layer of the current map by name or 1-based index.
---@param name string|integer Layer name or index from STI.
---@return table|nil
function map.GetTiledLayer(name)
    if (not map._map) or (name == nil) then return nil end
    if (type(name) ~= "string" and type(name) ~= "number") then return nil end
    return map._map.layers[name]
end

--- Return every Tiled layer of the current map in draw order.
---@return table[]
function map.GetTiledLayers()
    local list = {}
    local current = map._map
    if (not current) then return list end
    for i, layer in ipairs(current.layers) do
        list[i] = layer
    end
    return list
end

---Load a map: place every object's physics body and place the player.
---@param lua_file string
function map.Init(lua_file)
    if (map._initialized) then
        print("[InitWorld] Init skipped (already initialized)")
        return
    end
    map._initialized = true
    if (
        not lua_file or
        type(lua_file) ~= "string"
    ) then
        print("[Overworld - Maps] Error: Invalid lua file path.")
        return
    end

    world.Init()

    map.current = lua_file
    if (Overworld and Overworld.ResolveMapPath) then        map.current = Overworld.ResolveMapPath(lua_file)
    end
    map._map = sti(map.current, {"box2d"})
    map._map.draw_objects = false

    scan_layers(map._map)

    map._debug = Overworld.debug
    debug_drawer()

    map._mapper = Layers.add_external(function ()
        map._map:draw((320 - Camera.x) / 2, (240 - Camera.y) / 2, 2, 2)
    end, "Map")

    local startMark = map.objects.marks[1]
    if (startMark) then
        char.SetPosition(startMark.x, startMark.y, resolve_direction(startMark))
    end

    local realMark = Overworld.FindObject("mark", DATA.marker)
    if (realMark) then
        char.SetPosition(realMark.x, realMark.y, resolve_direction(realMark))
    end

    if (DATA.savedpos) then
        char.SetPosition(DATA.position[1], DATA.position[2], DATA.direction or "down")
        DATA.savedpos = false
    end

    char.Init()
end

function map.Update(dt)
    if (map._map and map._map.update) then
        map._map:update(dt)
    end

    world.Update(dt)
    if (char.UpdateSequence) then
        char.UpdateSequence(dt)
    end
    char.Update(dt)
    pushable.Update(dt, char)

    if (char.currentSprite and Overworld.follow_player) then
        Camera:setPosition(char.currentSprite.x, char.currentSprite.y)
    end

    if (char.currentSprite) then
        for i = #obj_sprites, 1, -1
        do
            local s = obj_sprites[i]
            if (s.y > char.currentSprite.y) then
                s.layer = "UponPlayer"
            else
                s.layer = "BelowPlayer"
            end
        end
    end

    map._debug = Overworld.debug
    if (not map._debug) then return end
    debug_keyboards()
    debug_drawer()
end

---Clean up all map objects, physics bodies and external draws.
function map.Destroy()
    pushable.Destroy()
    resetObjects(map.objects)
    world.ClearContacts()
    for _, t in pairs(map.debug_objects) do
        for i = #t, 1, -1 do
            t[i] = nil
        end
    end
    map.debug_objects = {}

    if (map._mapper) then
        Layers.remove_external(map._mapper)
        map._mapper = nil
    end
    if (map._debugger) then
        Layers.remove_external(map._debugger)
        map._debugger = nil
    end
    map._debug_drawed = false
    map._map = nil
    map._initialized = false

    char.Destroy()
end

map.char = char

return map
