local wave = ImportFile("Battle.Waves")
local EndWave = wave.EndWave
local Arena = Battle.mainarena
Player.canMove = true
Arena:Resize(155, 130)

local mask = Masks.New("rectangle", 320, 320, 155, 130, 0, 0)
local time = 0

--- Runs once per frame while the wave is active; keeps the mask on the arena.
---@param dt number Delta time in seconds.
function wave.Update(dt)
    -- Re-anchor the mask every frame, so the clipping still lines up if the box moves.
    mask:Follow(Arena.black)

    -- Frame counter: drives both the spawn rhythm and the end of the turn.
    time = time + 1

    -- One pair of walls every 60 frames, about one pair per second.
    if (time % 60 == 0) then
        -- Coin flip once per pair: both walls of the pair carry the same rule.
        local colorful = (math.random() <= 0.5)

        local bullet = Sprites.CreateSprite("px.png", "Bullets")

        -- px.png is a single pixel. Scale turns it into a 10x130 wall, exactly the
        -- box height, and SetStencils clips it so only the part inside shows.
        bullet:SetStencils({mask})
        bullet:Scale(10, 130)

        -- Any sprite with isBullet is included in the player's collision check.
        bullet.isBullet = true

        -- Constant horizontal speed: the sprite library moves it, Step does not have to.
        bullet.velocity.x = 3

        -- Start just outside the left edge and slide in from there.
        bullet.x = Arena.x - Arena.width / 2 - 10
        bullet.y = Arena.y

        -- Tint plus rule: orange hurts while standing still, blue hurts while moving.
        if (colorful) then
            bullet.color = {1, 0.5, 0}
            bullet.HurtMode = "orange"
        else
            bullet.color = {0, 1, 1}
            bullet.HurtMode = "blue"
        end

        -- Step only handles cleanup: the horizontal motion comes from velocity.x above.
        bullet.Step = function ()
            -- Fully past the right edge, nothing left to see.
            if (bullet.x >= Arena.x + Arena.width / 2 + 10) then
                bullet:Destroy()
            end
        end

        wave.Add(bullet)

        -- Second wall of the pair: same rule, spawned 20 px further left so it trails
        -- the first at the same speed. No tint is set here, which is what this turn
        -- demonstrates: the look and the rule are separate, only HurtMode hurts, but they are white.
        local bullet = Sprites.CreateSprite("px.png", "Bullets")
        bullet:SetStencils({mask})
        bullet:Scale(10, 130)
        bullet.isBullet = true
        bullet.velocity.x = 3
        bullet.x = Arena.x - Arena.width / 2 - 30
        bullet.y = Arena.y

        if (colorful) then
            bullet.HurtMode = "orange"
        else
            bullet.HurtMode = "blue"
        end

        bullet.Step = function ()
            -- Destroy once it is past the right edge, same as the first wall.
            if (bullet.x >= Arena.x + Arena.width / 2 + 10) then
                bullet:Destroy()
            end
        end

        wave.Add(bullet)
    end

    -- 360 frames is about 6 seconds at 60 fps.
    if (time == 360) then
        EndWave()
    end
end

return wave