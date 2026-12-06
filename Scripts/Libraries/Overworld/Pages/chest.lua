local page = {_active = false}
local elements = {}

local _x, _y = GetRelativePos(320, 240)
local block = SpawnBlock(_x, _y, 600, 440, 5)
block:Hide()
local line = Sprites.CreateSprite("px.png", "GUI")
line:Scale(2, 300)
line:MoveTo(_x, _y)
line.color = {0.5, 0, 0}
line.alpha = 0
local heart = Sprites.CreateSprite("Soul Library Sprites/spr_default_heart.png", "GUI")
heart.layer = heart.layer + 1
heart.alpha = 0
heart.color = {1, 0, 0}

local left_max = 0
local right_max = 0
local current_chest = "chest"

local in_section = 1
local in_channel = 1
local total_sect = 1

--- Opens the chest page and builds the item transfer UI.
---@param chest string
function page.Show(chest)
    if (not CHEST[chest]) then
        print("[Overworld] WARNING: chest '" .. tostring(chest) ..
            "' has no item list; using an empty one.")
        CHEST[chest] = {}
    end
    in_section = 1
    in_channel = 1
    left_max = #DATA.player.items
    right_max = #CHEST[chest]
    total_sect = math.max(1, left_max)
    current_chest = chest
    Char.controlling = false
    page._active = true

    local _x, _y = GetRelativePos(50, 97)
    heart.alpha = 1
    heart:MoveTo(_x, _y)
    local _x, _y = GetRelativePos(320, 240)
    line:MoveTo(_x, _y)
    line.alpha = 1
    block:UpdatePos(_x, _y)
    block:Show()

    local _x, _y = GetRelativePos(100, 30)
    local title = Typers.InstText.New(Localize.localizeText("Overworld.Chest.Title"), {_x, _y}, "GUI")
    table.insert(elements, title)
    local _x, _y = GetRelativePos(320, 405)
    local tip = Typers.InstText.New(Localize.localizeText("Overworld.Chest.Tip"), {_x, _y}, "GUI")
    tip:SetAlign("center")
    table.insert(elements, tip)

    for i = 1, 8
    do
        local _item = DATA.player.items[i]
        local def = _item and ITEMS.FindItemByID(_item)
        local _x, _y = GetRelativePos(70, 80 + (i - 1) * 30)
        local t = Typers.InstText.New((def and def.name) or "", {_x, _y}, "GUI")
        table.insert(elements, t)

        if (def and def._color) then
            t.color = def._color
        end
    end
    for i = 1, 10
    do
        local _item = CHEST[chest][i]
        local def = _item and ITEMS.FindItemByID(_item)
        local _x, _y = GetRelativePos(370, 80 + (i - 1) * 30)
        local t = Typers.InstText.New((def and def.name) or "", {_x, _y}, "GUI")
        table.insert(elements, t)

        if (def and def._color) then
            t.color = def._color
        end
    end
end

--- Rebuilds the item name labels for both inventory columns.
local function refreshItems()
    for i = 1, 18 do
        local item
        if (i <= 8) then
            item = DATA.player.items[i]
        else
            item = CHEST[current_chest][i - 8]
        end

        local t = elements[i + 2]
        local def = item and ITEMS.FindItemByID(item)
        t:SetText((def and def.name) or "")
        t.color = (def and def._color) or {1, 1, 1}
    end
end

--- Closes the chest page and restores character control.
function page.Hide()
    page._active = false
    block:Hide()
    block.white.color = {1, 1, 1}
    heart.alpha = 0
    line.alpha = 0
    Overworld.JustOnDialog()
    Char.controlling = true

    for i = #elements, 1, -1
    do
        local e = elements[i]
        e:Destroy()
        table.remove(elements, i)
    end
end

--- Handles cursor navigation and item transfer input while the page is open.
function page.Update()
    if (not page._active) then return end

    if (Controller.GetState("left") == 1) then
        in_section = 1
        total_sect = left_max
        local _x = GetRelativePos(50, 0)
        heart.x = _x
    elseif (Controller.GetState("right") == 1) then
        in_section = 2
        total_sect = right_max
        local _x = GetRelativePos(350, 0)
        heart.x = _x
    end

    if (Controller.GetState("up") == 1) then
        if (in_channel > 1) then
            in_channel = in_channel - 1
        end
    elseif (Controller.GetState("down") == 1) then
        if (in_channel < total_sect) then
            in_channel = in_channel + 1
        end
    end

    in_channel = math.max(1, math.min(in_channel, total_sect))
    local _, _y = GetRelativePos(0, 97 + (in_channel - 1) * 30)
    heart.y = _y

    if (Controller.GetState("confirm") == 1) then
        if (in_section == 1) then
            if (left_max <= 0 or right_max >= 10) then return end
            table.insert(CHEST[current_chest], DATA.player.items[in_channel])
            table.remove(DATA.player.items, in_channel)
            left_max  = #DATA.player.items
            right_max = #CHEST[current_chest]
            total_sect = (left_max < 1 and 1 or left_max)

            refreshItems()
        else
            if (left_max >= 8 or right_max <= 0) then return end
            table.insert(DATA.player.items, CHEST[current_chest][in_channel])
            table.remove(CHEST[current_chest], in_channel)
            left_max  = #DATA.player.items
            right_max = #CHEST[current_chest]
            total_sect = (right_max < 1 and 1 or right_max)

            refreshItems()
        end
    end

    if (Controller.GetState("cancel") == 1) then
        page.Hide()
    end
end

return page