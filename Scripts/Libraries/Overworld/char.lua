--- Overworld player: sprite, physics body, collision box, locks and contact queries.
local path = (...):match("(.-)[^%.]+$")
local world = require(path .. "world")

local char = {
    sprites = {
        up = {
            "Overworld/Frisk/spr_f_maincharau_0.png",
            "Overworld/Frisk/spr_f_maincharau_1.png",
            "Overworld/Frisk/spr_f_maincharau_2.png",
            "Overworld/Frisk/spr_f_maincharau_3.png",
        },
        down = {
            "Overworld/Frisk/spr_f_maincharad_0.png",
            "Overworld/Frisk/spr_f_maincharad_1.png",
            "Overworld/Frisk/spr_f_maincharad_2.png",
            "Overworld/Frisk/spr_f_maincharad_3.png",
        },
        left = {
            "Overworld/Frisk/spr_f_maincharal_0.png",
            "Overworld/Frisk/spr_f_maincharal_1.png",
            "Overworld/Frisk/spr_f_maincharal_0.png",
            "Overworld/Frisk/spr_f_maincharal_1.png",
        },
        right = {
            "Overworld/Frisk/spr_f_maincharar_0.png",
            "Overworld/Frisk/spr_f_maincharar_1.png",
            "Overworld/Frisk/spr_f_maincharar_0.png",
            "Overworld/Frisk/spr_f_maincharar_1.png",
        }
    },
    currentSprite = nil,
    direction = DATA.direction,
    animationFrame = 1,
    animationTime = 0,
    isMoving = false,
    controlling = true,
    cutscene = false,
    friskdance = (Global and Global.GetVariable and Global.GetVariable("EnableFriskDance")) or false,
    frisk_dancing = false,
    friskDanceTime = 0,
    mainstate = "",
    collision = {
        body = nil,
        shape = nil,
        fixture = nil,
    },
    collision_width_ratio = 0.95,
    collision_height_ratio = 1 / 3,
    walk_speed = 200,
    x = 0,
    y = 0,
}

local first_direction = ""
local d_pressing = false
local char_prevX, char_prevY = 0, 0
local body_lastX, body_lastY = nil, nil
local DANCE_STILL_EPS = 0.5
local DEFAULT_WALK_SPEED = 200
local locks = {}
local VALID_DIRECTIONS = { up = true, down = true, left = true, right = true }

--- Whether the player currently holds no named lock.
---@return boolean
local function syncControlling()
    char.controlling = (next(locks) == nil)
    return char.controlling
end

--- Compute the player's collision box dimensions in world pixels.
---@param sprite table Current player sprite.
---@return number box_w
---@return number box_h
---@return number sprite_w
---@return number sprite_h
local function boxMetrics(sprite)
    local sprite_w = (sprite.width or 0) * (sprite.xscale or 1)
    local sprite_h = (sprite.height or 0) * (sprite.yscale or 1)
    local box_w = sprite_w * (char.collision_width_ratio or 0.95)
    local box_h = sprite_h * (char.collision_height_ratio or 1 / 3)
    return box_w, box_h, sprite_w, sprite_h
end

--- The vertical offset from the sprite centre down to the physics body centre.
---@return number
local function bodyOffsetY()
    return char._body_offset_y or 0
end

--- Acquire a named lock on the player. The same reason only locks once.
---@param reason string Lock owner name, for example "dialog" or "sequence".
---@return boolean acquired True when this call added the lock.
function char.Lock(reason)
    if (type(reason) ~= "string" or reason == "") then
        print("[Char] WARNING: Lock requires a non-empty reason string.")
        return false
    end
    if (locks[reason]) then
        syncControlling()
        return false
    end
    locks[reason] = true
    syncControlling()
    return true
end

--- Release a named lock previously taken with `Char.Lock`.
---@param reason string Lock owner name.
---@return boolean released True when the lock was held and removed.
function char.Unlock(reason)
    if (type(reason) ~= "string" or not locks[reason]) then
        return false
    end
    locks[reason] = nil
    syncControlling()
    return true
end

--- Whether any lock is held, or the named lock specifically.
---@param reason string|nil Lock owner name, or nil to test every lock.
---@return boolean
function char.IsLocked(reason)
    if (reason == nil) then
        return next(locks) ~= nil
    end
    return locks[reason] == true
end

--- Names of every lock currently held, sorted alphabetically.
---@return string[]
function char.GetLocks()
    local names = {}
    for name in pairs(locks) do
        table.insert(names, name)
    end
    table.sort(names)
    return names
end

--- Release every lock and restore `Char.controlling`.
---@return nil
function char.ClearLocks()
    locks = {}
    syncControlling()
end

--- Return the player's axis-aligned box at a sprite-space point. The box is
--- derived from the current sprite's scaled size and the two collision ratios,
--- the same definition `Char.Init` uses for the physics fixture: horizontal
--- ratio defaults to 0.95 and the box keeps the bottom third of the sprite.
---@param x number|nil Sprite centre X; defaults to the current sprite.
---@param y number|nil Sprite centre Y; defaults to the current sprite.
---@return number|nil l
---@return number|nil t
---@return number|nil r
---@return number|nil b
function char.GetBox(x, y)
    local sprite = char.currentSprite
    if (not sprite) then return nil end

    local sx = x or sprite.x or char.x
    local sy = y or sprite.y or char.y
    local box_w, box_h, _, sprite_h = boxMetrics(sprite)
    local bottom = sy + sprite_h * 0.5
    return sx - box_w * 0.5, bottom - box_h, sx + box_w * 0.5, bottom
end

--- Replace the whole sprite table.
---@param tab table
function char.SetPlayerSprites(tab)
    if (not tab) then return end
    char.sprites = tab
end

--- Set the player's spawn position and (optionally) direction.
---@param x number
---@param y number
---@param direction string | nil
function char.SetPosition(x, y, direction)
    char.x = x or char.x
    char.y = y or char.y
    if (direction) then
        char.direction = direction
    end
end

--- Create the player's sprite and physics body. Call after the map is loaded.
--- The fixture uses the same box definition as `Char.GetBox`.
function char.Init()
    world.Init()

    char.Destroy()
    char.ClearLocks()
    char.cutscene = false

    char.currentSprite = Sprites.CreateSprite(char.sprites[char.direction][1], "Player")
    char.currentSprite:Scale(2, 2)
    char.currentSprite:MoveTo(char.x, char.y)

    local box_w, box_h, _, sprite_h = boxMetrics(char.currentSprite)
    local offset = sprite_h * 0.5 - box_h * 0.5
    char._body_offset_y = offset

    char.collision.body = SE.physics.newBody(world.physics_world, char.x, char.y + offset, "dynamic")
    char.collision.shape = SE.physics.newRectangleShape(char.collision.body, box_w, box_h)
    char.collision.shape:setDensity(1)
    char.collision.shape:setRestitution(0)
    char.collision.shape:setFriction(0.01)
    char.collision.shape:setUserData({type = "oworld.char"})
    char.collision.fixture = char.collision.shape
    char.collision.body:setFixedRotation(true)

    body_lastX, body_lastY = nil, nil
end

--- Remove the player's physics body and sprite.
function char.Destroy()
    if (char.ClearSequences) then
        char.ClearSequences()
    end
    char._script_active = false
    char._script_vx = 0
    char._script_vy = 0
    char._script_ghost = false
    char.ClearLocks()

    if (char.collision.body and not char.collision.body:isDestroyed()) then
        char.collision.body:destroy()
    end
    char.collision.body = nil
    char.collision.shape = nil
    char.collision.fixture = nil
    char._body_offset_y = nil

    if (char.currentSprite) then
        char.currentSprite:Destroy()
        char.currentSprite = nil
    end
end

--- Move the player so that the sprite centre lands on the given world point and
--- stop horizontal and vertical motion. The physics body (the collision box
--- centre) is kept below the sprite by the offset computed in `Char.Init`.
---@param x number
---@param y number
function char.Teleport(x, y)
    local offset = bodyOffsetY()
    local body = char.collision.body
    if (body and not body:isDestroyed()) then
        body:setLinearVelocity(0, 0)
        body:setPosition(x, y + offset)
        body_lastX, body_lastY = x, y + offset
    end

    if (char.currentSprite) then
        char.currentSprite:MoveTo(x, y)
    end
end

--- Apply a facing immediately and reset the walk animation to frame 1.
--- `Char.Face(dir)` is the sequence step that calls this; use this function
--- when a scene needs the turn right now without playing a sequence.
---@param direction string "up", "down", "left" or "right".
---@return boolean turned
function char.ApplyFace(direction)
    if (not VALID_DIRECTIONS[direction]) then
        print("[Char] WARNING: invalid facing direction '" .. tostring(direction) .. "'.")
        return false
    end

    char.direction = direction
    char.animationFrame = 1
    char.animationTime = 0
    if (char.currentSprite and char.sprites and char.sprites[direction]) then
        char.currentSprite:Set(char.sprites[direction][1])
    end
    return true
end

--- Whether the player is currently in physical contact with the given runtime
--- object, or with any object of a type (`"wall"`, `"warp"`, `"trigger"`, ...).
--- Contacts are tracked from the physics world's beginContact / endContact, so
--- every wall shape (rectangle, polygon, ellipse, rotated) matches the same way
--- the physics body actually blocks the player.
---@param target table|string Runtime object from `FindObject`, or an object type name.
---@param id number|string|nil Optional id filter when `target` is a type name.
---@return boolean
function char.IsTouching(target, id)
    local contacts = world.contacts
    if (not contacts) then return false end

    for _, entry in pairs(contacts) do
        local data = entry.data
        if (data) then
            if (type(target) == "table") then
                if (data.object == target) then return true end
            elseif (type(target) == "string") then
                if (data.type == target and (id == nil or data.id == id)) then
                    return true
                end
            end
        end
    end
    return false
end

--- Return every runtime object the player is currently touching, optionally
--- filtered by object type. Each object appears once.
---@param type_name string|nil Object type such as "wall" or "warp".
---@return table[]
function char.GetTouching(type_name)
    local list = {}
    local seen = {}
    local contacts = world.contacts
    if (not contacts) then return list end

    for _, entry in pairs(contacts) do
        local data = entry.data
        local obj = data and data.object
        if (obj and not seen[obj] and (type_name == nil or data.type == type_name)) then
            seen[obj] = true
            table.insert(list, obj)
        end
    end
    return list
end

--- Update the player: apply input or the active scripted move, move the body,
--- follow the fixture and advance the walk animation. Called every frame.
---@param dt number
function char.Update(dt)
    if (not char.currentSprite or not char.collision.body) then return end

    local speed = char.walk_speed or DEFAULT_WALK_SPEED
    local velbodyx, velbodyy = 0, 0

    local bx, by = char.collision.body:getX(), char.collision.body:getY()
    local prevX, prevY = body_lastX, body_lastY
    body_lastX, body_lastY = bx, by
    local moved_x = (prevX == nil) or (math.abs(bx - prevX) > DANCE_STILL_EPS)
    local moved_y = (prevY == nil) or (math.abs(by - prevY) > DANCE_STILL_EPS)
    local blocked = (not moved_x and not moved_y)

    if (char._script_active) then
        velbodyx = char._script_vx or 0
        velbodyy = char._script_vy or 0
        char.frisk_dancing = false
    elseif (char.controlling and not char.cutscene) then
        if (Controller.GetState(first_direction) <= 0) then
            first_direction = ""
        end

        if (Controller.GetState("left") > 0) then
            if (char.direction ~= "right") then velbodyx = -speed end
            if (first_direction == "" or not d_pressing) then
                char.direction = "left"
                first_direction = "left"
                d_pressing = true
            end
        end
        if (Controller.GetState("right") > 0) then
            if (char.direction ~= "left") then velbodyx = speed end
            if (first_direction == "" or not d_pressing) then
                char.direction = "right"
                first_direction = "right"
                d_pressing = true
            end
        end
        if (Controller.GetState("up") > 0) then
            if (char.direction ~= "down") then velbodyy = -speed end
            if (first_direction == "" or not d_pressing) then
                char.direction = "up"
                first_direction = "up"
                d_pressing = true
            end
        end
        if (Controller.GetState("down") > 0) then
            if (char.direction ~= "up") then velbodyy = speed end
            if (first_direction == "" or not d_pressing) then
                char.direction = "down"
                first_direction = "down"
                d_pressing = true
            end
        end

        local up_held = Controller.GetState("up") > 0
        local down_held = Controller.GetState("down") > 0
        local was_dancing = char.frisk_dancing
        if (char.friskdance and up_held and down_held) then
            char.frisk_dancing = (not moved_y) and (was_dancing or (blocked and velbodyy < 0))
        else
            char.frisk_dancing = false
        end
        if (was_dancing and not char.frisk_dancing) then
            char.direction = "up"
            char.friskDanceTime = 0
        end

        if (char.frisk_dancing) then
            velbodyy = -speed
            Step.UpdateTime()
        end
    else
        if (char.frisk_dancing) then
            char.direction = "up"
        end
        char.frisk_dancing = false
    end

    char.currentSprite:MoveTo(
        char.collision.body:getX(),
        char.collision.body:getY() - bodyOffsetY()
    )
    if (char._script_active and char._script_ghost) then
        char.collision.body:setLinearVelocity(0, 0)
    else
        char.collision.body:setLinearVelocity(velbodyx, velbodyy)
    end

    if (char.frisk_dancing) then
        char.animationTime = char.animationTime + dt
        if (char.animationTime >= 0.18) then
            char.animationFrame = char.animationFrame % #char.sprites[char.direction] + 1
            char.animationTime = 0
        end
        char.friskDanceTime = char.friskDanceTime + dt
        if (char.friskDanceTime >= (1 / 30)) then
            char.friskDanceTime = 0
            char.direction = (char.direction == "up") and "down" or "up"
        end
        char.isMoving = true
    elseif (velbodyx ~= 0 or velbodyy ~= 0) then
        char.animationTime = char.animationTime + dt
        if char.animationTime >= 0.18 then
            char.animationFrame = char.animationFrame % #char.sprites[char.direction] + 1
            char.animationTime = 0
        end
        if (char_prevX ~= char.currentSprite.x or char_prevY ~= char.currentSprite.y) then
            char_prevX = char.currentSprite.x
            char_prevY = char.currentSprite.y
            char.isMoving = true
            Step.UpdateTime()
        else
            char.isMoving = false
        end
    else
        char.isMoving = false
    end

    if (char.isMoving) then
        char.currentSprite:Set(char.sprites[char.direction][char.animationFrame])
    elseif (char.animationFrame ~= 1) then
        char.animationFrame = 1
        char.currentSprite:Set(char.sprites[char.direction][1])
    end
end

require(path .. "sequence").attach(char)

return char
