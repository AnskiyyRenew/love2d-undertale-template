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

    -- Frame counter: drives both the spawn and the end of the turn.
    time = time + 1

    -- One orb, spawned on the first frame.
    if (time == 1) then
        local bullet = Sprites.CreateSprite("bullet.png", "Bullets")

        -- Clip it to the box: only the part inside is drawn.
        bullet:SetStencils({mask})

        -- Any sprite with isBullet is included in the player's collision check.
        bullet.isBullet = true

        -- Per-bullet state: the point the orb is aiming at.
        bullet._target = {Player.sprite.x, Player.sprite.y}

        -- Called every frame after the sprite has applied its velocity.
        bullet.Step = function ()
            -- Re-read the player position, so the orb also follows a moving soul.
            bullet._target = {Player.sprite.x, Player.sprite.y}

            -- Turn the sprite towards the player. Cosmetic; the chase is MoveTo below.
            bullet.rotation = math.deg(math.atan2(Player.sprite.y - bullet.y, Player.sprite.x - bullet.x))

            -- Close 2% of the remaining gap each frame: fast while far away, slower
            -- as it gets close, and it never lands exactly on the player.
            bullet:MoveTo(
                bullet.x + (bullet._target[1] - bullet.x) * 0.02,
                bullet.y + (bullet._target[2] - bullet.y) * 0.02
            )
        end

        -- Register with the wave. This orb never destroys itself, so EndWave is
        -- the only thing that removes it.
        wave.Add(bullet)
    elseif (time == 300) then
        -- End the turn after 300 frames, about 5 seconds at 60 fps.
        EndWave()
    end
end

return wave