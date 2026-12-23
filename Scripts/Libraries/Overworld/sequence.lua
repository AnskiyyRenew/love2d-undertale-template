--- Scripted player movement: step descriptors, the CharSequence queue and its driver.
local sequence = {}

---@class CharSequence
---@field steps table[]
---@field index integer
---@field paused boolean
---@field blocked boolean
---@field done boolean
---@field running boolean
---@field _callbacks function[]

--- Attach the sequence constructors, player move commands and queue driver to `char`.
---@param char table Overworld player module.
function sequence.attach(char)
    local Sequence = {}
    Sequence.__index = Sequence

    local queue = {}
    local current = nil
    local MAX_STEPS_PER_FRAME = 256
    local ARRIVE_EPS = 0.0001

    local function cloneStep(step)
        local copy = {}
        for key, value in pairs(step) do
            copy[key] = value
        end
        return copy
    end

    local function validDirection(direction)
        return direction == "up" or direction == "down" or direction == "left" or direction == "right"
    end

    local function normalizeFirstDir(value)
        if (value == "horizontal" or value == "x" or value == "h") then
            return "horizontal"
        end
        if (value == "vertical" or value == "y" or value == "v") then
            return "vertical"
        end
        return nil
    end

    local function currentCenter()
        local body = char.collision.body
        if (body and not body:isDestroyed()) then
            local bx, by = body:getPosition()
            return bx, by - (char._body_offset_y or 0)
        end
        local sprite = char.currentSprite
        if (sprite) then
            return sprite.x, sprite.y
        end
        return char.x, char.y
    end

    local function facingFor(dx, dy, fallback)
        if (math.abs(dx) > math.abs(dy)) then
            return (dx > 0) and "right" or "left"
        end
        if (dy ~= 0) then
            return (dy > 0) and "down" or "up"
        end
        return fallback
    end

    local function setScriptMove(vx, vy, ghost)
        char._script_active = true
        char._script_vx = vx
        char._script_vy = vy
        char._script_ghost = ghost == true
    end

    local function clearScriptMove()
        char._script_active = false
        char._script_vx = 0
        char._script_vy = 0
        char._script_ghost = false
    end

    local function stopBody()
        local body = char.collision.body
        if (body and not body:isDestroyed()) then
            body:setLinearVelocity(0, 0)
        end
    end

    local function restoreHide(seq)
        local sprite = seq._hide_sprite
        if (sprite) then
            sprite.visible = seq._hide_prev ~= false
            seq._hide_sprite = nil
            seq._hide_prev = nil
        end
    end

    local function fireDone(seq)
        local callbacks = seq._callbacks
        seq._callbacks = {}
        for i = 1, #callbacks do
            local ok, err = pcall(callbacks[i], seq)
            if (not ok) then
                print("[Char] ERROR: sequence completion callback failed: " .. tostring(err))
            end
        end
    end

    local function startNext()
        current = table.remove(queue, 1)
        if (current) then
            current.queued = false
            current.running = true
            current.index = 1
            return true
        end
        char.Unlock("sequence")
        return false
    end

    local function finishCurrent()
        local seq = current
        if (not seq) then return end
        current = nil
        seq.running = false
        seq.done = true
        clearScriptMove()
        restoreHide(seq)
        if (#queue > 0) then
            startNext()
            fireDone(seq)
        else
            char.Unlock("sequence")
            fireDone(seq)
        end
    end

    --- Create a sequence from step descriptors. Steps are copied, so one
    --- descriptor table can be reused in several sequences.
    ---@param steps table[]|table
    ---@return CharSequence
    function char.Sequence(steps)
        if (type(steps) == "table" and steps.kind) then
            steps = {steps}
        end
        local list = {}
        if (type(steps) == "table") then
            for i = 1, #steps do
                local step = steps[i]
                if (type(step) == "table" and step.kind) then
                    list[i] = cloneStep(step)
                end
            end
        end
        return setmetatable({
            steps = list,
            index = 1,
            paused = false,
            blocked = false,
            done = false,
            running = false,
            queued = false,
            _callbacks = {},
        }, Sequence)
    end

    --- Queue a straight or L-shaped walk in sprite space.
    --- `first_dir` ("horizontal" or "vertical") walks the horizontal or vertical
    --- leg first; when omitted the walk moves straight towards the target.
    --- `dir` forces the facing for the whole walk, `speed` overrides
    --- `Char.walk_speed`, and `stopOnWall = false` walks through walls instead
    --- of stopping on the first block.
    ---@param x number Target sprite-space X.
    ---@param y number Target sprite-space Y.
    ---@param opts table|nil { dir, speed, first_dir, stopOnWall }
    ---@return table step
    function char.WalkTo(x, y, opts)
        opts = opts or {}
        return {
            kind = "walk",
            x = x,
            y = y,
            dir = opts.dir,
            speed = opts.speed,
            stopOnWall = opts.stopOnWall,
            first_dir = opts.first_dir,
        }
    end

    --- Face a direction without moving.
    ---@param direction string "up", "down", "left" or "right".
    ---@return table step
    function char.Face(direction)
        return {kind = "face", dir = direction}
    end

    --- Wait for a number of seconds; `hide = true` hides the player sprite meanwhile.
    ---@param seconds number
    ---@param opts table|nil { hide }
    ---@return table step
    function char.Delay(seconds, opts)
        opts = opts or {}
        return {
            kind = "delay",
            seconds = tonumber(seconds) or 0,
            hide = opts.hide == true,
        }
    end

    --- Run a callback when the sequence reaches this step.
    ---@param fn function
    ---@return table step
    function char.Do(fn)
        if (type(fn) ~= "function") then
            print("[Char] WARNING: Do expects a function.")
        end
        return {kind = "call", fn = fn}
    end

    --- Wait until a predicate returns true.
    ---@param predicate function
    ---@return table step
    function char.WaitUntil(predicate)
        if (type(predicate) ~= "function") then
            print("[Char] WARNING: WaitUntil expects a function.")
        end
        return {kind = "until", predicate = predicate}
    end

    --- Start a sequence. A sequence or a step list given while another
    --- sequence is running waits in the queue; `Char.Lock("sequence")` is held
    --- until the last queued sequence finishes.
    ---@param input CharSequence|table
    ---@return CharSequence|nil seq
    function char.Play(input)
        if (not char.currentSprite) then
            print("[Char] WARNING: Play ignored before the player sprite exists.")
            return nil
        end
        local seq = input
        if (getmetatable(input) ~= Sequence) then
            seq = char.Sequence(input)
        end
        if (seq.done or seq.running or seq.queued) then
            print("[Char] WARNING: Play ignored a sequence that already started.")
            return seq
        end
        seq.queued = true
        table.insert(queue, seq)
        char.Lock("sequence")
        if (not current) then
            startNext()
        end
        return seq
    end

    --- Cancel one queued or running sequence without firing completion callbacks.
    ---@return CharSequence self
    function Sequence:Cancel()
        if (self.done) then return self end
        self.done = true
        self.queued = false
        if (current == self) then
            self.running = false
            current = nil
            clearScriptMove()
            stopBody()
            restoreHide(self)
            if (#queue > 0) then
                startNext()
            else
                char.Unlock("sequence")
            end
        else
            for i = #queue, 1, -1 do
                if (queue[i] == self) then
                    table.remove(queue, i)
                end
            end
        end
        return self
    end

    --- Pause step advancement; the current walk stops in place.
    ---@return CharSequence self
    function Sequence:Pause()
        self.paused = true
        if (current == self) then
            clearScriptMove()
            stopBody()
            local step = self.steps[self.index]
            if (step and step.kind == "walk") then
                step._driving = false
                step._last_x = nil
                step._last_y = nil
                step._last_dt = 0
            end
        end
        return self
    end

    --- Resume a paused sequence.
    ---@return CharSequence self
    function Sequence:Resume()
        self.paused = false
        return self
    end

    ---@return boolean
    function Sequence:IsDone()
        return self.done == true
    end

    --- Register a callback fired once when the sequence finishes normally.
    ---@param fn function
    ---@return CharSequence self
    function Sequence:OnDone(fn)
        if (type(fn) ~= "function") then return self end
        if (self.done) then
            local ok, err = pcall(fn, self)
            if (not ok) then
                print("[Char] ERROR: sequence completion callback failed: " .. tostring(err))
            end
        else
            table.insert(self._callbacks, fn)
        end
        return self
    end

    --- Drop every running or queued sequence and release the sequence lock.
    --- Completion callbacks are not fired.
    function char.ClearSequences()
        clearScriptMove()
        if (current) then
            restoreHide(current)
            current.running = false
            current.done = true
            current = nil
            stopBody()
        end
        for i = 1, #queue do
            local seq = queue[i]
            seq.queued = false
            seq.done = true
        end
        queue = {}
        if (char.IsLocked("sequence")) then
            char.Unlock("sequence")
        end
    end

    local function enterWalk(step)
        local cx, cy = currentCenter()
        local first = nil
        if (step.first_dir ~= nil) then
            first = normalizeFirstDir(step.first_dir)
            if (not first) then
                print("[Char] WARNING: unknown first_dir '" .. tostring(step.first_dir) ..
                    "'; walking straight to the target.")
            end
        end

        local legs
        if (first == "horizontal") then
            legs = {
                {x = step.x, y = cy},
                {x = step.x, y = step.y},
            }
        elseif (first == "vertical") then
            legs = {
                {x = cx, y = step.y},
                {x = step.x, y = step.y},
            }
        else
            legs = {
                {x = step.x, y = step.y},
            }
        end

        step._legs = legs
        step._leg = 1
        step._driving = false
        step._last_x = nil
        step._last_y = nil
        step._last_dt = 0
        step._ghost = (step.stopOnWall == false)
        step.blocked = false
    end

    local function enterStep(seq, step)
        step._entered = true
        if (step.kind == "walk") then
            enterWalk(step)
        elseif (step.kind == "face") then
            char.ApplyFace(step.dir)
        elseif (step.kind == "delay") then
            step._time = 0
            if (step.hide and char.currentSprite) then
                local sprite = char.currentSprite
                seq._hide_sprite = sprite
                seq._hide_prev = (sprite.visible ~= false)
                sprite.visible = false
            end
        elseif (step.kind == "call") then
            if (type(step.fn) == "function") then
                local ok, err = pcall(step.fn, seq)
                if (not ok) then
                    print("[Char] ERROR: sequence step failed: " .. tostring(err))
                end
            end
        end
    end

    local function updateWalk(seq, step, dt)
        local sprite = char.currentSprite
        local body = char.collision.body
        if (not sprite) or (not body) or body:isDestroyed() then
            return "blocked"
        end

        local speed = tonumber(step.speed) or char.walk_speed or 200
        if (speed <= 0) then
            speed = char.walk_speed or 200
        end
        local forced_dir = validDirection(step.dir) and step.dir or nil

        while true do
            local leg = step._legs[step._leg]
            if (not leg) then return "done" end

            local cx, cy = currentCenter()
            local dx, dy = leg.x - cx, leg.y - cy
            local dist = math.sqrt(dx * dx + dy * dy)
            local max_step = speed * dt

            if (dist <= max_step or dist < ARRIVE_EPS) then
                if (dist >= ARRIVE_EPS) then
                    local dir = forced_dir or facingFor(dx, dy, char.direction)
                    char.Teleport(leg.x, leg.y)
                    char.ApplyFace(dir)
                end
                step._leg = step._leg + 1
                step._driving = false
                step._last_x = nil
                step._last_y = nil
                if (step._ghost) then
                    clearScriptMove()
                end
                if (step._leg > #step._legs) then
                    return "done"
                end
            else
                local ux, uy = dx / dist, dy / dist
                local dir = forced_dir or facingFor(ux, uy, char.direction)
                char.direction = dir
                setScriptMove(ux * speed, uy * speed, step._ghost)

                if (step._ghost) then
                    local move = math.min(max_step, dist - ARRIVE_EPS)
                    if (move > 0) then
                        char.Teleport(cx + ux * move, cy + uy * move)
                    end
                elseif (step._driving and step._last_x and (step._last_dt or 0) > 0 and dt > 0) then
                    local mdx, mdy = cx - step._last_x, cy - step._last_y
                    local progress = mdx * ux + mdy * uy
                    local expected = speed * step._last_dt
                    if (progress <= math.max(0.0001, expected * 0.05)) then
                        step.blocked = true
                        seq.blocked = true
                        clearScriptMove()
                        return "blocked"
                    end
                end

                step._last_x = cx
                step._last_y = cy
                step._last_dt = dt
                step._driving = true
                return "moving"
            end
        end
    end

    local function updateDelay(seq, step, dt)
        step._time = (step._time or 0) + dt
        if (step._time >= (tonumber(step.seconds) or 0)) then
            restoreHide(seq)
            return "done"
        end
        return "waiting"
    end

    local function updateUntil(step)
        if (type(step.predicate) ~= "function") then
            return "done"
        end
        local ok, ready = pcall(step.predicate)
        if (not ok) then
            print("[Char] ERROR: WaitUntil predicate failed: " .. tostring(ready))
            return "done"
        end
        if (ready) then
            return "done"
        end
        return "waiting"
    end

    --- Advance the active sequence. Called once per frame from `Map.Update`
    --- after the physics step and before `Char.Update` applies the move.
    ---@param dt number
    function char.UpdateSequence(dt)
        if (type(dt) ~= "number" or dt < 0) then dt = 0 end
        clearScriptMove()

        local count = 0
        while (current and count < MAX_STEPS_PER_FRAME) do
            count = count + 1
            local seq = current
            if (seq.paused) then break end

            local step = seq.steps[seq.index]
            if (not step) then
                finishCurrent()
                break
            end

            if (not step._entered) then
                enterStep(seq, step)
                if (current ~= seq or seq.done) then
                    break
                end
            end

            local status
            if (step.kind == "walk") then
                status = updateWalk(seq, step, dt)
            elseif (step.kind == "face" or step.kind == "call") then
                status = "done"
            elseif (step.kind == "delay") then
                status = updateDelay(seq, step, dt)
            elseif (step.kind == "until") then
                status = updateUntil(step)
            else
                print("[Char] WARNING: unknown sequence step kind '" .. tostring(step.kind) .. "'.")
                status = "done"
            end

            if (status == "done" or status == "blocked") then
                seq.index = seq.index + 1
            else
                break
            end
        end
    end
end

return sequence
