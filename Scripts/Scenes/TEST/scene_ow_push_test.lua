local scene = {}
local ow = ImportFile("Overworld")
ow.Init("Maps/test_pushable.lua")
ow.SetMapAlign("center", "bottom")

local rock = ow.FindObject("wall", 1)
local plate = ow.FindObject("trigger", 1) or ow.FindObject("trigger")

local font = Fonts.New("determination_mono.ttf", 13, "mono")
font:setFilter("nearest", "nearest")

local was_on_plate = false

if (rock) then
    rock:SetPushable(true, {
        sprite = "Overworld/NPC/Ruins/spr_rock_0.png",
        hold = true,
        on_push = function (block, dir)
            print("[push_test] push " .. tostring(dir))
        end,
        on_arrive = function (block, dir)
            local col, row = block:GetCell()
            local on = block:IsOn(plate)
            print("[push_test] arrive " .. tostring(dir) .. " cell " .. col .. "," .. row ..
                " on_plate=" .. tostring(on))
            if (on and not was_on_plate) then
                Audio.PlaySound("snd_chime.wav")
            end
            was_on_plate = on
        end,
        on_blocked = function (block, dir)
            print("[push_test] blocked " .. tostring(dir))
            Audio.PlaySound("snd_ding.wav")
        end,
    })
end

--- Updates the overworld and the pressure plate state.
---@param dt number Seconds elapsed since the previous frame.
function scene.update(dt)
    ow.Update(dt)
end

--- Draws the overworld plus a short status line for the test.
function scene.draw()
    ow.Draw()
    local text = "rock not found"
    if (rock) then
        local col, row = rock:GetCell()
        text = string.format(
            "rock cell %d,%d   moving %s   on plate %s",
            col,
            row,
            tostring(rock:IsMoving()),
            tostring(rock:IsOn(plate))
        )
    end
    SE.graphics.setFont(font)
    SE.graphics.setColor(0, 0, 0, 1)
    SE.graphics.print(text, 13, 13)
    SE.graphics.setColor(1, 1, 1, 1)
    SE.graphics.print(text, 12, 12)
    SE.graphics.print("walk into the rock and hold a direction to push it continuously", 12, 30)
    SE.graphics.print("orange debug boxes mark push_barriers (turn on Overworld.debug)", 12, 48)
end

--- Releases the overworld state and clears every layer.
function scene.clear()
    ow.Clear()
    Layers.clear()
end

return scene
