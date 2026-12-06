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

    -- One bullet every 40 frames; the first spawn lands on frame 40.
    if (time % 40 == 0) then
        local bullet = Sprites.CreateSprite("bullet.png", "Bullets")

        -- Random column, kept 8 px away from both walls so the sprite cannot poke out.
        bullet.x = math.random(Arena.x - Arena.width / 2 + 8, Arena.x + Arena.width / 2 - 8)

        -- Clip it to the box: only the part inside is drawn.
        -- x is set above; y keeps its default 240, which is just above the box.
        bullet:SetStencils({mask})

        -- Any sprite with isBullet is included in the player's collision check.
        bullet.isBullet = true

        -- Per-bullet state: current fall speed and the bounces still allowed.
        bullet._gravity = 0
        bullet._left_bounce_time = 2

        -- Called every frame after the sprite has applied its velocity.
        bullet.Step = function ()
            -- Speed up a little each frame, so the fall accelerates.
            bullet._gravity = bullet._gravity + 0.05

            -- Bounce: at the box floor, reverse the speed, keep 70% of it,
            -- and use up one bounce.
            if (
                bullet.y >= Arena.y + Arena.height / 2 - bullet.height / 2 and
                bullet._left_bounce_time > 0
            ) then
                bullet._gravity = -bullet._gravity
                bullet._gravity = bullet._gravity * 0.7
                bullet._left_bounce_time = bullet._left_bounce_time - 1
            end

            -- Move by the speed above. Plain coordinate maths: velocity is unused.
            bullet.y = bullet.y + bullet._gravity

            -- Far below the screen: nothing left to show, so drop it.
            if (bullet.y >= 420) then
                bullet:Destroy()
            end
        end

        -- Register with the wave. Add also wraps Destroy, so the bullet leaves
        -- wave.objects the moment it calls Destroy() in Step.
        wave.Add(bullet)
    end

    -- 600 frames is about 10 seconds at 60 fps.
    if (time == 600) then
        EndWave()
    end
end

return wave