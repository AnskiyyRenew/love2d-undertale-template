--- Battle Game APIs, attached to encounter tables via metatable (__index), so `self` is the encounter table.

local battle_methods = {}

--- Internal: validate and normalize an item definition
local function normalize_item(item)
    local _item = item

    if (not _item or type(_item) ~= "table") then
        print("[Battle - Items] WARNING: Invalid item.")
        _item = {id = "STONE", name = "Stone"}
    end

    if (not _item.id or type(_item.id) ~= "string") then
        print("[Battle - Items] WARNING: Invalid item id.")
        _item = {id = "STONE", name = "Stone"}
    end

    if (not _item.name or type(_item.name) ~= "string") then
        print("[Battle - Items] WARNING: Invalid item name.")
        _item = {id = "STONE", name = "Stone"}
    end

    if (_item._color and type(_item._color) ~= "table") then
        print("[Battle - Items] WARNING: Invalid item color.")
        _item = {id = "BLOODSTONE", _color = {1, 0, 0}, name = "BloodStone"}
    end

    return _item
end

--- Internal: validate and set defaults for an enemy definition.
--- `fill_encounter_defaults` also fills the fields an encounter table would
--- otherwise have to repeat by hand (damage, rewards, HP bar, spare/kill flags).
---@param enemy_data table
---@param fill_encounter_defaults boolean|nil
local function normalize_enemy(enemy_data, fill_encounter_defaults)
    local e = {}

    if (enemy_data and type(enemy_data) == "table") then
        for k, v in pairs(enemy_data) do
            e[k] = v
        end
    end

    if (not e.id or type(e.id) ~= "string") then
        print("[Battle - Enemy] WARNING: Invalid enemy id, using default.")
        e.id = "UNKNOWN"
    end

    if (not e.name) then
        e.name = e.id
    end

    if (not e.maxhp or type(e.maxhp) ~= "number") then
        e.maxhp = 1
    end

    if (not e.hp or type(e.hp) ~= "number") then
        e.hp = e.maxhp
    end

    if (not e.defensetext) then
        e.defensetext = "MISS"
    end

    if (not e.misstext) then
        e.misstext = "MISS"
    end

    if (not e.actions or type(e.actions) ~= "table") then
        e.actions = {}
    end

    if (not e.position or type(e.position) ~= "table") then
        e.position = {320, 240}
    end

    if (fill_encounter_defaults) then
        if (type(e.maxdamage) ~= "number") then
            print("[Battle - Enemy] WARNING: '" .. tostring(e.id) .. "' has no maxdamage; using 0.")
            e.maxdamage = 0
        end
        if (type(e.dmg_float) ~= "number") then e.dmg_float = 2 end
        if (type(e.gold) ~= "number") then e.gold = 0 end
        if (type(e.exp) ~= "number") then e.exp = 0 end
        if (e.show_hpbar == nil) then e.show_hpbar = true end
        if (e.canspare == nil) then e.canspare = true end
        if (e.killable == nil) then e.killable = true end
    end

    return e
end

--- Internal: normalize an encounter enemy table. Underscore-prefixed so it is
--- not part of the public encounter API; `Battle.SetGame` uses it to fill the
--- fields that used to be copied into every `Game/Encounter/*.lua`.
battle_methods._normalizeEnemy = normalize_enemy

--- Add a validated item to the encounter's item list.
function battle_methods.AddItem(self, item)
    local _item = normalize_item(item)

    if (not self.items) then
        self.items = {}
    end

    table.insert(self.items, _item)
    return _item
end

--- Add a validated enemy to the encounter's enemy list.
---Assigns a unique `_id` and fills defaults for missing fields.
function battle_methods.AddEnemy(self, enemy_data)
    local e = normalize_enemy(enemy_data)

    if (not self.enemy_id or type(self.enemy_id) ~= "number") then
        self.enemy_id = 1
    end

    e._id = self.enemy_id
    self.enemy_id = self.enemy_id + 1

    if (not self.enemies) then
        self.enemies = {}
    end

    table.insert(self.enemies, e)
    return e
end

--- Give enemy #`index` its own animation instance, and hand that instance back.
---
--- `enemy.animation` starts as the animation *module*; this call swaps it for a
--- fresh `New(pos)` instance carrying bound methods, so a scene drives it with
--- plain dot calls. Calling this twice is harmless and returns the same handle.
---@param index integer Position in `self.enemies` (1-based).
---@param ... any
---@return table|nil anim The instance now stored at `enemy.animation`.
function battle_methods.InitAnimation(self, index, ...)
    local enemy = self.enemies and self.enemies[index]
    if (not enemy or not enemy.animation) then
        print("[Game - Animation] WARNING: Enemy #" .. tostring(index) .. " has no animation.")
        return
    end

    local module = enemy.animation

    if (Battle.IsAnimInstance(module)) then
        Battle.BindAnimation(module)
        return module
    end

    if (type(module) ~= "table" or not module.New) then
        print("[Game - Animation] WARNING: Enemy #" .. tostring(index)
            .. " animation has no New(pos); call Game:InitAnimation from the scene.")
        return
    end

    local created_instance = false
    local ok, err = pcall(function (...)
        enemy.animation = module.New(...)
        created_instance = true
    end, ...)

    if (not ok) then
        print("[Game - Animation] Error: " .. err)
        return
    end

    local anim = enemy.animation
    if (not created_instance or type(anim) ~= "table") then
        return
    end

    anim.enemy = enemy

    Battle.BindAnimation(anim, module)

    return anim
end

--- Find an enemy by its string `id` (e.g. "SOL", "SINCERA") and apply forced damage / attack.
---@param id string
---@param value any
function battle_methods.ForceAttack(self, id, value)
    for _, en in ipairs(self.enemies or {}) do
        if (en.id == id) then
            Battle.attack.Restart(en)
        end
    end

    print("[Battle - forceAttack] WARNING: No enemy found with id = " .. tostring(id))
    return nil
end

return battle_methods
