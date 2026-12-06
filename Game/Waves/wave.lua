local wave = ImportFile("Battle.Waves")
local EndWave = wave.EndWave
local Arena = Battle.mainarena
local bones = wave.Import("Attacks.Bones")
Player.canMove = true
Arena:Resize(155, 130)

local mask = Masks.New("rectangle", 320, 320, 155, 130, 0, 0)
local time = 0

--- Runs once per frame; updates the bones, follows the arena and ends the wave.
---@param dt number Delta time in seconds.
function wave.Update(dt)
    bones.Update(dt)
    mask:Follow(Arena.black)

    time = time + 1
    if (time == 300) then
        EndWave()
    end
end

return wave