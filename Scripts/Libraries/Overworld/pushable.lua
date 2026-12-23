--- Pushable overworld walls: a grid block the player can shove one cell at a time
--- and scripts can slide, with push-only barriers that stop nothing else.
---@class PushableModule
local path = (...):match("(.-)[^%.]+$")
local playerChar = require(path .. "char")
local pushable = {}

pushable.CATEGORY_BARRIER = 2
pushable.MASK_BARRIER = 0

pushable.add_sprite = nil
pushable.remove_sprite = nil

local DEFAULT_DURATION = 0.12
local DEFAULT_STEP = 40
local PLAYER_HALF_W = 19
local PLAYER_HALF_H = 10
local PLAYER_SPEED = 200
local TOUCH_EPS = 5
local OVERLAP_EPS = 0.05

local DIR_VECTORS = {
    up = {0, -1},
    down = {0, 1},
    left = {-1, 0},
    right = {1, 0},
}

local DIR_NAMES = {"up", "down", "left", "right"}

local states = {}
local blocks = {}

--- Print a callback failure without breaking the push loop.
---@param message string Error text from pcall.
local function report_error(message)
    print("[Overworld] ERROR: pushable callback failed: " .. tostring(message))
end

--- Run an optional callback as `callback(block, dir)`.
---@param entry table
---@param callback function|nil
---@param dir string
local function fire(entry, callback, dir)
    if (type(callback) ~= "function") then return end
    local ok, message = pcall(callback, entry, dir)
    if (not ok) then
        report_error(message)
    end
end

--- SAT test between an axis-aligned rect and a convex polygon.
---@param x number
---@param y number
---@param w number
---@param h number
---@param xs number[] World-space vertex x coordinates.
---@param ys number[] World-space vertex y coordinates.
---@param count integer
---@return boolean
local function rect_overlaps_polygon(x, y, w, h, xs, ys, count)
    local min_x, max_x = xs[1], xs[1]
    local min_y, max_y = ys[1], ys[1]
    for i = 2, count do
        if (xs[i] < min_x) then min_x = xs[i] end
        if (xs[i] > max_x) then max_x = xs[i] end
        if (ys[i] < min_y) then min_y = ys[i] end
        if (ys[i] > max_y) then max_y = ys[i] end
    end
    if (max_x - x <= OVERLAP_EPS) or ((x + w) - min_x <= OVERLAP_EPS) then return false end
    if (max_y - y <= OVERLAP_EPS) or ((y + h) - min_y <= OVERLAP_EPS) then return false end

    local corners_x = {x, x + w, x + w, x}
    local corners_y = {y, y, y + h, y + h}

    for i = 1, count do
        local j = (i % count) + 1
        local ax = -(ys[j] - ys[i])
        local ay = xs[j] - xs[i]
        local len = math.sqrt(ax * ax + ay * ay)
        if (len > 0) then
            ax = ax / len
            ay = ay / len
            local first = xs[1] * ax + ys[1] * ay
            local pmin, pmax = first, first
            for k = 2, count do
                local v = xs[k] * ax + ys[k] * ay
                if (v < pmin) then pmin = v end
                if (v > pmax) then pmax = v end
            end
            local rfirst = corners_x[1] * ax + corners_y[1] * ay
            local rmin, rmax = rfirst, rfirst
            for k = 2, 4 do
                local v = corners_x[k] * ax + corners_y[k] * ay
                if (v < rmin) then rmin = v end
                if (v > rmax) then rmax = v end
            end
            if (pmax <= rmin + OVERLAP_EPS) or (rmax <= pmin + OVERLAP_EPS) then return false end
        end
    end
    return true
end

--- Test between an axis-aligned rect and a circle.
---@param x number
---@param y number
---@param w number
---@param h number
---@param cx number
---@param cy number
---@param radius number
---@return boolean
local function rect_overlaps_circle(x, y, w, h, cx, cy, radius)
    local nx = math.max(x, math.min(cx, x + w))
    local ny = math.max(y, math.min(cy, y + h))
    local dx, dy = cx - nx, cy - ny
    local r = radius - OVERLAP_EPS
    if (r < 0) then r = 0 end
    return (dx * dx + dy * dy) < (r * r)
end

--- Whether any active solid fixture other than the block and the player
--- overlaps the world rect at `x, y`.
---@param entry table
---@param x number
---@param y number
---@return boolean
local function rect_blocked(entry, x, y)
    local body = entry.body
    local physics_world = body and body:getWorld()
    if (not physics_world) then return false end
    local w, h = entry.width, entry.height
    local blocked = false

    physics_world:queryShapesInArea(x, y, x + w, y + h, function (shape)
        if (blocked) then return false end
        if (shape == entry.fixture) or shape:isSensor() then return true end
        local fbody = shape:getBody()
        if (not fbody) or fbody:isDestroyed() or (not fbody:isActive()) then return true end
        local data = shape:getUserData()
        if (data) then
            if (data.type == "oworld.char") then return true end
            if (data.object == entry) then return true end
            if (data.object and data.object.enabled == false) then return true end
        end

        local stype = shape:getType()
        if (stype == "polygon") then
            local pts = {shape:getPoints()}
            local count = math.floor(#pts / 2)
            if (count >= 3) then
                local xs, ys = {}, {}
                for i = 1, count do
                    xs[i], ys[i] = fbody:getWorldPoint(pts[i * 2 - 1], pts[i * 2])
                end
                if (rect_overlaps_polygon(x, y, w, h, xs, ys, count)) then
                    blocked = true
                    return false
                end
            end
        elseif (stype == "circle") then
            local lx, ly = shape:getPoint()
            local cx, cy = fbody:getWorldPoint(lx, ly)
            if (rect_overlaps_circle(x, y, w, h, cx, cy, shape:getRadius())) then
                blocked = true
                return false
            end
        end
        return true
    end)

    return blocked
end

--- Ask the block's `can_enter` rule whether the next cell is allowed.
---@param entry table
---@param state table
---@param dir string
---@param dx number
---@param dy number
---@return boolean
local function cell_allowed(entry, state, dir, dx, dy)
    if (type(state.can_enter) ~= "function") then return true end
    local step = state.step
    local col = math.floor(entry.x / step + 0.5) + dx
    local row = math.floor(entry.y / step + 0.5) + dy
    local ok, result = pcall(state.can_enter, entry, dir, col, row)
    if (not ok) then
        print("[Overworld] ERROR: can_enter callback failed: " .. tostring(result))
        return false
    end
    return result and true or false
end

--- Place the static body on the entry's top-left cell position.
---@param entry table
local function sync_body(entry)
    entry.body:setPosition(entry.x + entry.width * 0.5, entry.y + entry.height * 0.5)
end

--- Start sliding one cell in a direction after checking the destination cell.
---@param entry table
---@param state table
---@param dir string
---@param cells_left integer
---@param from_walk boolean
---@return boolean
local function begin_cell(entry, state, dir, cells_left, from_walk)
    local vec = DIR_VECTORS[dir]
    if (not vec) then return false end
    local dx, dy = vec[1], vec[2]
    if (not cell_allowed(entry, state, dir, dx, dy)) then return false end
    local to_x = entry.x + dx * state.step
    local to_y = entry.y + dy * state.step
    if (rect_blocked(entry, to_x, to_y)) then return false end
    local speed = state.speed
    local speed_cap = playerChar.walk_speed or PLAYER_SPEED
    if (from_walk and state.repeat_push and speed > speed_cap) then
        speed = speed_cap
    end
    state.slide = {
        dir = dir,
        dx = dx,
        dy = dy,
        cells_left = cells_left,
        from_x = entry.x,
        from_y = entry.y,
        to_x = to_x,
        to_y = to_y,
        progress = 0,
        speed = speed,
        from_walk = from_walk,
    }
    return true
end

local walk_attempt
local touching_face

--- Whether the player is still pressed behind the block after a slide.
---@param entry table
---@param state table
---@param slide table
---@param player_body love.Body|nil
---@param dt number
---@return boolean
local function can_continue(entry, state, slide, player_body, dt)
    if (not player_body) then return false end
    if (state.used[slide.dir]) then return false end
    if (Controller.GetState(slide.dir) <= 0) then return false end
    local eps = slide.speed * dt + 2
    if (eps < TOUCH_EPS) then eps = TOUCH_EPS end
    return touching_face(entry, player_body, slide.dir, eps)
end

--- Advance the active slide by this frame's time.
---@param entry table
---@param state table
---@param dt number
---@param player_body love.Body|nil
local function update_slide(entry, state, dt, player_body)
    local slide = state.slide
    slide.progress = slide.progress + slide.speed * dt
    if (slide.progress >= state.step) then
        entry.x = slide.to_x
        entry.y = slide.to_y
        state.slide = nil
        sync_body(entry)
        local cells_left = slide.cells_left - 1
        fire(entry, state.on_arrive, slide.dir)
        if (cells_left > 0 and states[entry] == state and state.slide == nil and entry.enabled ~= false) then
            if (not begin_cell(entry, state, slide.dir, cells_left, slide.from_walk)) then
                fire(entry, state.on_blocked, slide.dir)
            end
        elseif (cells_left <= 0 and slide.from_walk and state.repeat_push and state.slide == nil
            and states[entry] == state and entry.enabled ~= false) then
            if (can_continue(entry, state, slide, player_body, dt)) then
                walk_attempt(entry, state, slide.dir)
            end
        end
        return
    end
    entry.x = slide.from_x + slide.dx * slide.progress
    entry.y = slide.from_y + slide.dy * slide.progress
    sync_body(entry)
end

--- Whether the player's body is pressed against the block face for `dir`.
---@param entry table
---@param player_body love.Body
---@param dir string
---@param eps number|nil Contact tolerance in world pixels.
---@return boolean
touching_face = function (entry, player_body, dir, eps)
    eps = eps or TOUCH_EPS
    local bx = entry.x + entry.width * 0.5
    local by = entry.y + entry.height * 0.5
    local hw = entry.width * 0.5
    local hh = entry.height * 0.5
    local left, right = bx - hw, bx + hw
    local top, bottom = by - hh, by + hh
    local px, py = player_body:getX(), player_body:getY()
    local half_w, half_h = PLAYER_HALF_W, PLAYER_HALF_H
    local l, t, r, b = playerChar.GetBox(0, 0)
    if (l and t and r and b) then
        half_w = (r - l) * 0.5
        half_h = (b - t) * 0.5
    end

    if (dir == "right") then
        return math.abs((px + half_w) - left) <= eps
            and (py + half_h) > top and (py - half_h) < bottom
    elseif (dir == "left") then
        return math.abs((px - half_w) - right) <= eps
            and (py + half_h) > top and (py - half_h) < bottom
    elseif (dir == "down") then
        return math.abs((py + half_h) - top) <= eps
            and (px + half_w) > left and (px - half_w) < right
    end
    return math.abs((py - half_h) - bottom) <= eps
        and (px + half_w) > left and (px - half_w) < right
end

--- Handle one walk-in push attempt in one direction.
---@param entry table
---@param state table
---@param dir string
walk_attempt = function (entry, state, dir)
    if (not state.dirs[dir]) then
        state.used[dir] = true
        fire(entry, state.on_bump, dir)
        return
    end
    if (type(state.can_push) == "function") then
        local ok, result = pcall(state.can_push, entry, dir)
        if (not ok) then
            print("[Overworld] ERROR: can_push callback failed: " .. tostring(result))
            result = false
        end
        if (not result) then
            state.used[dir] = true
            fire(entry, state.on_bump, dir)
            return
        end
    end
    if (not begin_cell(entry, state, dir, 1, true)) then
        state.used[dir] = true
        fire(entry, state.on_blocked, dir)
        return
    end
    if (not state.repeat_push) then
        state.used[dir] = true
    end
    fire(entry, state.on_push, dir)
end

--- Read the direction keys and start a walk-in push when touching a block.
---@param entry table
---@param state table
---@param player_body love.Body
local function update_walk(entry, state, player_body)
    for i = 1, #DIR_NAMES do
        local dir = DIR_NAMES[i]
        local held = Controller.GetState(dir) > 0
        if (not held) then
            state.used[dir] = nil
        elseif (not state.used[dir]) and touching_face(entry, player_body, dir) then
            walk_attempt(entry, state, dir)
        end
    end
end

--- Turn a rectangle wall entry into a pushable block.
---@param entry table Wall runtime object from `Map.objects.walls`.
---@param opts table|nil `sprite`, `dirs`, `step`, `duration`, `hold`, `can_push`, `can_enter`, `on_push`, `on_arrive`, `on_blocked`, `on_bump`.
---@param unit number|nil Default step in world pixels, one map tile.
---@return table entry
function pushable.Enable(entry, opts, unit)
    if (not entry) or states[entry] then return entry end
    if (type(entry) ~= "table") or (not entry.body) or (not entry.fixture) then
        print("[Overworld] WARNING: SetPushable only applies to solid map objects.")
        return entry
    end
    if (entry.body:isDestroyed()) or (entry.fixture:isDestroyed()) then
        print("[Overworld] WARNING: SetPushable called on a destroyed object.")
        return entry
    end
    if (entry.solid_shape ~= "rect") or (math.abs(entry.body:getAngle()) > 0.0001) then
        print("[Overworld] WARNING: SetPushable needs an unrotated rectangle wall.")
        return entry
    end

    if (type(opts) ~= "table") then opts = {} end

    local dirs = {}
    if (type(opts.dirs) == "table") then
        for _, name in ipairs(opts.dirs) do
            if (DIR_VECTORS[name]) then dirs[name] = true end
        end
    else
        for i = 1, #DIR_NAMES do dirs[DIR_NAMES[i]] = true end
    end

    local step = tonumber(opts.step) or tonumber(unit) or DEFAULT_STEP
    if (step <= 0) then step = tonumber(unit) or DEFAULT_STEP end
    local duration = tonumber(opts.duration) or DEFAULT_DURATION
    if (duration <= 0) then duration = DEFAULT_DURATION end

    local state = {
        dirs = dirs,
        step = step,
        duration = duration,
        speed = step / duration,
        repeat_push = opts.hold == true,
        can_push = opts.can_push,
        can_enter = opts.can_enter,
        on_push = opts.on_push,
        on_arrive = opts.on_arrive,
        on_blocked = opts.on_blocked,
        on_bump = opts.on_bump,
        used = {},
        slide = nil,
    }

    sync_body(entry)

    if (opts.sprite) then
        local sprite = Sprites.CreateSprite(opts.sprite, "BelowPlayer")
        sprite:Scale(2, 2)
        sprite:MoveTo(entry.x + entry.width * 0.5, entry.y + entry.height * 0.5)
        entry.sprite = sprite
        if (pushable.add_sprite) then
            pushable.add_sprite(sprite)
        end
    end

    states[entry] = state
    blocks[#blocks + 1] = entry
    return entry
end

--- Turn a pushable block back into a plain static wall at its current cell.
---@param entry table
---@return table entry
function pushable.Disable(entry)
    local state = states[entry]
    if (not state) then return entry end

    if (state.slide) then
        local slide = state.slide
        state.slide = nil
        entry.x = slide.from_x
        entry.y = slide.from_y
    end
    if (entry.body and not entry.body:isDestroyed()) then
        sync_body(entry)
    end

    if (entry.sprite) then
        if (pushable.remove_sprite) then
            pushable.remove_sprite(entry.sprite)
        end
        entry.sprite:Destroy()
        entry.sprite = nil
    end

    states[entry] = nil
    for i = #blocks, 1, -1 do
        if (blocks[i] == entry) then
            table.remove(blocks, i)
            break
        end
    end
    return entry
end

--- Release every block sprite; call when the map is torn down.
function pushable.Destroy()
    for i = #blocks, 1, -1 do
        local entry = blocks[i]
        if (entry.sprite) then
            if (pushable.remove_sprite) then
                pushable.remove_sprite(entry.sprite)
            end
            if (entry.sprite.Destroy) then
                entry.sprite:Destroy()
            end
            entry.sprite = nil
        end
        states[entry] = nil
        blocks[i] = nil
    end
end

--- Whether the object is currently a pushable block.
---@param entry table
---@return boolean
function pushable.IsPushable(entry)
    return states[entry] ~= nil
end

--- Whether the block is in the middle of a slide.
---@param entry table
---@return boolean
function pushable.IsMoving(entry)
    local state = states[entry]
    return state ~= nil and state.slide ~= nil
end

--- Move a pushable block from script; ignores `can_push` and `dirs`.
---@param entry table
---@param dir string `"up"`, `"down"`, `"left"` or `"right"`.
---@param cells integer|nil Number of cells to slide, one when omitted.
---@return boolean started
function pushable.Push(entry, dir, cells)
    local state = states[entry]
    if (not state) or (state.slide) then return false end
    if (entry.enabled == false) then return false end
    if (not DIR_VECTORS[dir]) then return false end
    if (cells == nil) then cells = 1 end
    cells = tonumber(cells)
    if (not cells) or (cells < 1) then return false end
    cells = math.floor(cells)
    if (not begin_cell(entry, state, dir, cells, false)) then
        fire(entry, state.on_blocked, dir)
        return false
    end
    fire(entry, state.on_push, dir)
    return true
end

--- Grid cell of the block's top-left corner.
---@param entry table
---@return integer
---@return integer
function pushable.GetCell(entry)
    local state = states[entry]
    local step = (state and state.step) or DEFAULT_STEP
    return math.floor(entry.x / step + 0.5), math.floor(entry.y / step + 0.5)
end

--- Whether the block sits on a target: a trigger-like rect holds the block
--- centre, a mark-like point falls inside the block's own rectangle.
---@param entry table
---@param target table Runtime object such as a trigger, mark or wall entry.
---@return boolean
function pushable.IsOn(entry, target)
    if (not entry) or (not target) then return false end
    local cx = entry.x + entry.width * 0.5
    local cy = entry.y + entry.height * 0.5
    local tw = target.width or 0
    local th = target.height or 0
    if (tw > 0) or (th > 0) then
        return cx >= target.x and cx <= target.x + tw
            and cy >= target.y and cy <= target.y + th
    end
    return target.x >= entry.x and target.x <= entry.x + entry.width
        and target.y >= entry.y and target.y <= entry.y + entry.height
end

--- Step every pushable block: slides, player pushes and sprite syncing.
---@param dt number Frame time in seconds.
---@param char table Overworld character module.
function pushable.Update(dt, char)
    if (not dt) or (dt < 0) then dt = 0 end
    local snapshot = {}
    for i = 1, #blocks do snapshot[i] = blocks[i] end

    for i = 1, #snapshot do
        local entry = snapshot[i]
        local state = states[entry]
        local body = entry.body
        if (state and body and not body:isDestroyed()) then
            local player_body = nil
            if (char and char.controlling and not char.cutscene and char.collision) then
                player_body = char.collision.body
                if (player_body and player_body:isDestroyed()) then
                    player_body = nil
                end
            end
            if (entry.enabled == false) then
                if (state.slide) then
                    local slide = state.slide
                    state.slide = nil
                    entry.x = slide.from_x
                    entry.y = slide.from_y
                    sync_body(entry)
                end
            elseif (state.slide) then
                update_slide(entry, state, dt, player_body)
            elseif (player_body) then
                update_walk(entry, state, player_body)
            else
                state.used = {}
            end
            if (entry.sprite and states[entry] == state) then
                entry.sprite:MoveTo(entry.x + entry.width * 0.5, entry.y + entry.height * 0.5)
            end
        end
    end
end

return pushable
