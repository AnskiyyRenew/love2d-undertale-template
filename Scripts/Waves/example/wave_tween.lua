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

    -- Frame counter: the phases below are scheduled against it, not against dt.
    time = time + 1

    -- One bullet, spawned on the first frame.
    if (time == 1) then
        local bullet = Sprites.CreateSprite("bullet.png", "Bullets")
        bullet.x = 320
        bullet:Scale(2, 2)

        -- Clip it to the box: only the part inside is drawn.
        bullet:SetStencils({mask})

        -- Any sprite with isBullet is included in the player's collision check.
        bullet.isBullet = true

        -- Drop in from the top: y starts at its default 240 and ends 16 px above
        -- the floor. Arguments: setter, easing, direction, begin, final, duration
        -- in frames.
        Tween.CreateTween(function (v)
            bullet.y = v
        end, "Bounce", "Out", bullet.y, 320 + 65 - 16, 90)

        -- Called every frame after the sprite has applied its velocity.
        bullet.Step = function ()
            -- Each phase starts on a fixed frame of the wave, so a single bullet walks
            -- through the whole sequence: down, back up, to the middle, then out.
            if (time == 120) then
                -- Rise again to 16 px below the box ceiling, ease in and out.
                Tween.CreateTween(function (v)
                    bullet.y = v
                end, "Quad", "InOut", bullet.y, 320 - 65 + 16, 60)
            elseif (time == 200) then
                -- Overshoot the middle and settle back into it.
                Tween.CreateTween(function (v)
                    bullet.y = v
                end, "Back", "InOut", bullet.y, 320, 60)
            elseif (time == 260) then
                -- Finally slide up and leave the top of the box.
                Tween.CreateTween(function (v)
                    bullet.y = v
                end, "Quad", "In", bullet.y, 230, 40)
            end
        end

        -- Register with the wave. This bullet never destroys itself, so EndWave
        -- is what takes it out of wave.objects.
        wave.Add(bullet)
    elseif (time == 360) then
        -- End the turn after the last tween has finished.
        EndWave()
    end
end

return wave