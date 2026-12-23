local world = {}

world.interactions = {
    can_interact = false,
    current_object = nil,
    current_id = 0,
    current_obj = nil,
    touching = {},
}

world.contacts = {}

--- Store a contact count keyed by the non-player fixture so one fixture pair
--- maps to the runtime object its user data carries.
---@param fixtureA love.Fixture
---@param fixtureB love.Fixture
---@param dataA table
---@param dataB table
---@return love.Fixture|nil other
---@return table|nil other_data
local function playerOther(fixtureA, fixtureB, dataA, dataB)
    if (dataA.type == "oworld.char") then
        return fixtureB, dataB
    end
    if (dataB.type == "oworld.char") then
        return fixtureA, dataA
    end
    return nil, nil
end

---@param fixtureA love.Fixture
---@param fixtureB love.Fixture
---@param dataA table
---@param dataB table
local function trackBegin(fixtureA, fixtureB, dataA, dataB)
    local other, other_data = playerOther(fixtureA, fixtureB, dataA, dataB)
    if (not other) then return end

    local entry = world.contacts[other]
    if (entry) then
        entry.count = entry.count + 1
    else
        world.contacts[other] = {fixture = other, data = other_data or {}, count = 1}
    end
end

---@param fixtureA love.Fixture
---@param fixtureB love.Fixture
---@param dataA table
---@param dataB table
local function trackEnd(fixtureA, fixtureB, dataA, dataB)
    local other = playerOther(fixtureA, fixtureB, dataA, dataB)
    if (not other) then return end

    local entry = world.contacts[other]
    if (not entry) then return end
    entry.count = entry.count - 1
    if (entry.count <= 0) then
        world.contacts[other] = nil
    end
end

--- Drop every tracked player contact.
function world.ClearContacts()
    world.contacts = {}
end

--- Check whether one side of a contact is the player ("oworld.char") and the
--- other side is the given object type.
---@param dataA table
---@param dataB table
---@param objectType string
---@return boolean
local function isPlayerCollision(dataA, dataB, objectType)
    return (dataA and dataA.type == "oworld.char" and dataB and dataB.type == objectType) or
           (dataB and dataB.type == "oworld.char" and dataA and dataA.type == objectType)
end

--- When the oworld.char is colliding with an object, remember its type and id.
---@param dataA table
---@param dataB table
---@param objectType string
local function handleInteraction(dataA, dataB, objectType)
    world.interactions.can_interact = true
    world.interactions.current_object = objectType
    local obj = dataA.object or dataB.object
    world.interactions.current_obj = obj
    if (dataA.type == objectType) then world.interactions.current_id = dataA.id end
    if (dataB.type == objectType) then world.interactions.current_id = dataB.id end

    local found = false
    for i = 1, #world.interactions.touching do
        if (world.interactions.touching[i].object == obj) then
            found = true
            break
        end
    end
    if (not found) then
        table.insert(world.interactions.touching, {
            type = objectType,
            id = world.interactions.current_id,
            object = obj,
        })
    end

    if (Overworld and Overworld.debug) then
        print("Player collided with " .. objectType)
        print(dataA.id or dataB.id)
    end
end

--- Remove the object from the touched list; if others remain, keep the first
--- as the "current" interaction.
---@param dataA table
---@param dataB table
---@param objectType string
local function clearInteraction(dataA, dataB, objectType)
    local obj = dataA.object or dataB.object
    for i = #world.interactions.touching, 1, -1 do
        local t = world.interactions.touching[i]
        if (t.object == obj and t.type == objectType) then
            table.remove(world.interactions.touching, i)
            break
        end
    end

    if (#world.interactions.touching == 0) then
        world.interactions.current_id = 0
        world.interactions.current_object = nil
        world.interactions.current_obj = nil
        world.interactions.can_interact = false
    else
        local t = world.interactions.touching[1]
        world.interactions.current_object = t.type
        world.interactions.current_id = t.id
        world.interactions.current_obj = t.object
        world.interactions.can_interact = true
    end
end

local function beginContact(a, b)
    if (not a or not b) then return end
    local fixtureA, fixtureB = a, b
    local dataA = fixtureA:getUserData() or {}
    local dataB = fixtureB:getUserData() or {}
    trackBegin(fixtureA, fixtureB, dataA, dataB)

    local interactionTypes = {"warp", "chest", "sign", "save", "trigger"}
    for _, objType in ipairs(interactionTypes) do
        if (isPlayerCollision(dataA, dataB, objType)) then
            local obj = dataA.object or dataB.object
            if (not obj or obj.enabled ~= false) then
                handleInteraction(dataA, dataB, objType)
            end
            break
        end
    end
end

local function endContact(a, b)
    if (not a or not b) then return end
    local dataA = a:getUserData() or {}
    local dataB = b:getUserData() or {}
    trackEnd(a, b, dataA, dataB)

    local clearTypes = {"warp", "chest", "sign", "save", "trigger"}
    for _, objType in ipairs(clearTypes) do
        if (isPlayerCollision(dataA, dataB, objType)) then
            clearInteraction(dataA, dataB, objType)
            break
        end
    end
end

---Create the physics world and register the collision callbacks.
function world.Init()
    world.contacts = {}
    if (world.physics_world and not world.physics_world:isDestroyed()) then
        return
    end

    world.physics_world = SE.physics.newWorld(0, 0, true)
    world.physics_world:setCallbacks(beginContact, endContact)

    world.interactions = {
        can_interact = false,
        current_object = nil,
        current_id = 0,
        current_obj = nil,
        touching = {},
    }
end

---Step the physics world. Called every frame from map.Update.
---@param dt number
function world.Update(dt)
    if (world.physics_world and not world.physics_world:isDestroyed()) then
        world.physics_world:update(dt)
    end
end

---Destroy the physics world (and every body/fixture inside it).
function world.Destroy()
    if (world.physics_world and not world.physics_world:isDestroyed()) then
        world.physics_world:destroy()
    end
    world.physics_world = nil
    world.contacts = {}

    world.interactions = {
        can_interact = false,
        current_object = nil,
        current_id = 0,
        current_obj = nil,
        touching = {},
    }
end

return world
