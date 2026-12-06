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
    -- Re-anchor the mask every frame, in case the box moves.
    mask:Follow(Arena.black)

    -- Frame counter: drives both the spawn rhythm and the end of the turn.
    time = time + 1

    -- A new ring of 10 bullets every 10 frames.
    if (time % 10 == 0) then
        -- Coin flip picks the swirl direction for the whole ring.
        local r = math.random()
        local offsetvalue = (r > 0.5) and 2 or -2

        -- Random phase, so each ring sits at a slightly different rotation.
        local roffset = math.random(-20, 20)
        for i = 1, 10
        do
            local bullet = Sprites.CreateSprite("bullet.png", "Bullets")

            -- All 10 start on one point above the box and spread outward from there.
            bullet:MoveTo(320, 160)
            bullet.isBullet = true

            -- Evenly spaced angles, 36 degrees apart, plus the ring phase.
            bullet._offset = 360 / 10 * i + roffset

            -- Distance already covered from that centre point.
            bullet._distance = 0

            -- Called every frame after the sprite has applied its velocity.
            bullet.Step = function ()
                -- Constant outward speed, 3 px per frame.
                bullet._distance = bullet._distance + 3

                -- The angle keeps turning while the distance grows, so the straight
                -- line bends into a spiral.
                bullet._offset = bullet._offset + offsetvalue
                bullet:MoveTo(
                    320 + bullet._distance * math.cos(math.rad(bullet._offset)),
                    160 + bullet._distance * math.sin(math.rad(bullet._offset))
                )

                -- 600 px from the centre is well off screen.
                if (bullet._distance >= 600) then
                    bullet:Destroy()
                end
            end
            wave.Add(bullet)
        end
    end

    -- 600 frames is about 10 seconds at 60 fps.
    if (time == 600) then
        EndWave()
    end
end

return wave