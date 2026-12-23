--- SText: a builder callback (self:addText / setFont / nextSentence / ...) fills a
local render = require("Scripts.Libraries.Typers.render")
local wrap = require("Scripts.Libraries.Typers.wrap")

---@class Typers.STextModule
---@field insts table Instance list owned by the module.
local typers = {
    insts = {}
}

local function charlen(byte)
    local len = 0
    local byte = string.byte(byte)
    if (byte >= 0 and byte <= 127) then
        len = 1
    elseif (byte >= 192 and byte <= 223) then
        len = 2
    elseif (byte >= 224 and byte <= 239) then
        len = 3
    elseif (byte >= 240 and byte <= 247) then
        len = 4
    end
    return len
end

local fonts_cache = {}
local function getFont(name, size)
    local key = name .. "_" .. size
    if (fonts_cache[key]) then
        return fonts_cache[key]
    else
        local font = Fonts.New(name, size, "mono")
        font:setFilter("nearest", "nearest")
        fonts_cache[key] = font
        return font
    end
end

local text_cache = {}
local function getTextCacheKey(font, char)
    local font_key = tostring(font):match("0x%x+") or tostring(font)
    return font_key .. "_" .. char
end

local function getTextObject(font, char)
    local key = getTextCacheKey(font, char)
    local cache_entry = text_cache[key]
    if (cache_entry) then
        cache_entry.refs = cache_entry.refs + 1
        return cache_entry.text_obj
    else
        local text_obj = SE.graphics.newText(font, char)
        text_cache[key] = {
            text_obj = text_obj,
            refs = 1
        }
        return text_obj
    end
end

local function releaseTextObject(font, char)
    local key = getTextCacheKey(font, char)
    local cache_entry = text_cache[key]
    if not cache_entry then return end

    cache_entry.refs = cache_entry.refs - 1
    if (cache_entry.refs <= 0) then
        if (cache_entry.text_obj and cache_entry.text_obj.release) then
            cache_entry.text_obj:release()
        end
        text_cache[key] = nil
    end
end

--- Parse a hex color string to {r,g,b} in the 0-1 range.
---@param hex table
local function hexToColor(hex)
    if (type(hex) ~= "string") then return nil end
    local h = hex:gsub("#", "")
    if (#h >= 6) then
        local r = tonumber(h:sub(1, 2), 16) / 255
        local g = tonumber(h:sub(3, 4), 16) / 255
        local b = tonumber(h:sub(5, 6), 16) / 255
        if (r and g and b) then
            return {r, g, b}
        end
    end
    return nil
end

--- Normalize color values (auto-detect 0-255 vs 0-1).
---@param r number
---@param g number
---@param b number
local function normalizeColor(r, g, b)
    if (r > 1 or g > 1 or b > 1) then
        return {r / 255, g / 255, b / 255}
    end
    return {r, g, b}
end

--- Split a string into characters, handling multi-byte UTF-8.
---@param text table
local function splitChars(text)
    local chars = {}
    local i = 1
    while (i <= #text) do
        local byte = text:sub(i, i)
        local len = charlen(byte)
        table.insert(chars, text:sub(i, i + len - 1))
        i = i + len
    end
    return chars
end

function typers.BondFont(byte, engfont, non_engfont, engfunc, non_engfunc)
    if (charlen(byte) == 1) then
        engfunc()
        return getFont(engfont.font, engfont.size)
    else
        non_engfunc()
        return getFont(non_engfont.font, non_engfont.size)
    end
end

function typers.CreateBondFont(engfont, non_engfont, engfunc, non_engfunc)
    return {
        engfont = engfont,
        non_engfont = non_engfont,
        engfunc = engfunc,
        non_engfunc = non_engfunc
    }
end

local function createBubble(x, y, w, h, layer)
    local bubble = {}
    local offsetX, offsetY = -10, 10
    local bubble_layer = layer - 0.0001

    bubble.main_rect_h = Sprites.CreateSprite("px.png", bubble_layer)
    bubble.main_rect_h:MoveTo(x + offsetX, y + offsetY)
    bubble.main_rect_h:Scale(w, h - 40)
    bubble.main_rect_h.alpha = 0
    bubble.main_rect_h:Pivot(0, 0)

    bubble.main_rect_v = Sprites.CreateSprite("px.png", bubble_layer)
    bubble.main_rect_v:MoveTo(
        bubble.main_rect_h.x + bubble.main_rect_h.xscale / 2,
        bubble.main_rect_h.y + bubble.main_rect_h.yscale / 2
    )
    bubble.main_rect_v:Scale(w - 40, h)
    bubble.main_rect_v.alpha = 0

    bubble.tail = Sprites.CreateSprite("Bubble/spr_bubbletail.png", bubble_layer)
    bubble.tail:MoveTo(x + offsetX, y)
    bubble.tail.alpha = 0

    bubble.corner_ul = Sprites.CreateSprite("Bubble/spr_bubblecorner.png", bubble_layer)
    bubble.corner_ul:MoveTo(bubble.main_rect_h.x + 10, bubble.main_rect_h.y - 10)
    bubble.corner_ul.alpha = 0

    bubble.corner_ur = Sprites.CreateSprite("Bubble/spr_bubblecorner.png", bubble_layer)
    bubble.corner_ur:MoveTo(bubble.main_rect_h.x + bubble.main_rect_h.xscale - 10, bubble.main_rect_h.y - 10)
    bubble.corner_ur.xscale = -1
    bubble.corner_ur.alpha = 0

    bubble.corner_dl = Sprites.CreateSprite("Bubble/spr_bubblecorner.png", bubble_layer)
    bubble.corner_dl:MoveTo(bubble.main_rect_h.x + 10, bubble.main_rect_h.y + bubble.main_rect_h.yscale + 10)
    bubble.corner_dl.yscale = -1
    bubble.corner_dl.alpha = 0

    bubble.corner_dr = Sprites.CreateSprite("Bubble/spr_bubblecorner.png", bubble_layer)
    bubble.corner_dr:MoveTo(bubble.main_rect_h.x + bubble.main_rect_h.xscale - 10, bubble.main_rect_h.y + bubble.main_rect_h.yscale + 10)
    bubble.corner_dr.xscale = -1
    bubble.corner_dr.yscale = -1
    bubble.corner_dr.alpha = 0

    return bubble
end

local function showBubble(bubble, direction, position)
    if (not bubble) then return end
    bubble.main_rect_h.alpha = 1
    bubble.main_rect_v.alpha = 1
    bubble.tail.alpha = 1
    bubble.corner_ul.alpha = 1
    bubble.corner_ur.alpha = 1
    bubble.corner_dl.alpha = 1
    bubble.corner_dr.alpha = 1

    local tail = bubble.tail
    local dir = direction:lower()
    if (dir == "left") then
        tail:MoveTo(bubble.main_rect_h.x, bubble.main_rect_h.y + (position * bubble.main_rect_h.yscale))
        tail.rotation = 0
    elseif (dir == "right") then
        tail.rotation = 180
        tail:MoveTo(bubble.main_rect_h.x + bubble.main_rect_h.xscale, bubble.main_rect_h.y + (position * bubble.main_rect_h.yscale))
    elseif (dir == "up") then
        tail.rotation = 90
        tail:MoveTo(bubble.main_rect_h.x + (position * bubble.main_rect_h.xscale), bubble.main_rect_h.y - 20)
    elseif (dir == "down") then
        tail.rotation = -90
        tail:MoveTo(bubble.main_rect_h.x + (position * bubble.main_rect_h.xscale), bubble.main_rect_h.y + bubble.main_rect_h.yscale + 20)
    end
end

local function hideBubble(bubble)
    if (not bubble) then return end
    bubble.main_rect_h.alpha = 0
    bubble.main_rect_v.alpha = 0
    bubble.tail.alpha = 0
    bubble.corner_ul.alpha = 0
    bubble.corner_ur.alpha = 0
    bubble.corner_dl.alpha = 0
    bubble.corner_dr.alpha = 0
end

local function removeBubble(bubble)
    if (not bubble) then return end
    bubble.main_rect_h:Remove()
    bubble.main_rect_v:Remove()
    bubble.tail:Remove()
    bubble.corner_ul:Remove()
    bubble.corner_ur:Remove()
    bubble.corner_dl:Remove()
    bubble.corner_dr:Remove()
end

--- Width of the next break unit queued from `from` onward, in pen pixels. A
--- Latin word stays whole, a multi-byte glyph is one unit on its own, and the
--- walk stops at the first break character or at the first item that is not a
--- letter, so a wait, a speed change or a sentence break keeps its own place in
--- the queue.
---@param typer table
---@param from number
---@return number
local function queued_word_width(typer, from)
    local total = 0
    local started = false

    for i = from, #typer.queue do
        local item = typer.queue[i]
        if (item.type ~= "letter") then break end
        if (item.char == " " or item.char == "\n" or item.char == "\t") then break end

        if (wrap.is_wide(item.char)) then
            if (started) then break end
            return total + wrap.advance(typer, item.char, getFont, getFont(item.font, item.fontsize))
        end

        total = total + wrap.advance(typer, item.char, getFont, getFont(item.font, item.fontsize))
        started = true
    end

    return total
end

---@param fn fun(builder: table) Callback that emits the text through the builder.
---@param position number[]|nil {x, y}.
---@param layer number|nil
---@param size number[]|nil {width, height} bubble box.
---@param mode string|nil
---@return Typers.SText
function typers.New(fn, position, layer, size, mode)
    local typer = {
        letters = {},
        letter_count = 0,
        max_letters = 1000,
        queue = {},
        queue_index = 1,
    }

    setmetatable(typer, {
        __index = function(t, k)
            if k == "layer" then
                return rawget(t, "_layer_value")
            end
            return rawget(t, k)
        end,
        __newindex = function(t, k, v)
            if k == "layer" then
                rawset(t, "_layer_value", v)
                Layers.mark_dirty()
            elseif k == "font" then
                rawset(t, k, v)
                if (t.bondfont) then
                    t.bondfont.engfont.font = v
                    t.bondfont.non_engfont.font = v
                    t.bondfont.engfunc = function() end
                    t.bondfont.non_engfunc = function() end
                end
            elseif k == "fontsize" then
                rawset(t, k, v)
                if (t.bondfont) then
                    t.bondfont.engfont.size = v
                    t.bondfont.non_engfont.size = v
                    t.bondfont.engfunc = function() end
                    t.bondfont.non_engfunc = function() end
                end
            else
                rawset(t, k, v)
            end
        end
    })

    typer.type = "objects"
    typer.cantype = true
    typer._layer_value = (layer or 0)
    typer.x = (position[1] or 320)
    typer.y = (position[2] or 240)
    typer.size = (size or {640, 0})
    typer.portrait = {
        image = nil,
        files = {},
        index = {},
        interval = 1 / 10,
        mode = "looponce",
        scale = {2, 2},
        active = false,
        offset_applied = false
    }
    typer.portrait.image = Sprites.CreateSprite("px.png", typer.layer)
    if (typer.portrait.image and typer.portrait.image.animation) then
        typer.portrait.image:MoveTo(typer.x, typer.y + 55)
        typer.portrait.image.visible = false
    end

    typer.time = 0
    typer.dint = 1 / 15
    typer.interval = 1 / 15
    typer.waittime = 0
    typer.waiting_for_confirm = false

    typer.pos = {
        offset = {0, 0},
        relative = {0, 0}
    }

    typer.color = {1, 1, 1}
    typer.outline = nil
    typer.alpha = 1
    typer.scale = 1
    typer.fontsize = 27
    typer.font = "determination_mono.ttf"
    typer.auto_wrap = false
    typer._star_padding_active = false
    typer._last_letter_char = nil
    typer._last_letter_wide = false

    typer.skip = {
        canskip = true,
        skipping = false,
        skipcount = 1,
        absolute = false
    }

    typer.voices = {"v_monster.wav"}
    typer.bondfont = {
        engfont = {font = "determination_mono.ttf", size = 27},
        non_engfont = {font = "simsun.ttc", size = 13},
        engfunc = function()
            typer.scale = 1
            typer.pos.offset[1] = typer.pos.offset[1] + 0
            typer.pos.relative[1] = 4
            typer.pos.relative[2] = 0
        end,
        non_engfunc = function()
            typer.scale = 2
            typer.pos.offset[1] = typer.pos.offset[1] + 4
            typer.pos.relative[1] = 4
            typer.pos.relative[2] = 4
        end
    }
    typer.use_bondfont = true

    typer.mode = mode or "manual"
    typer.bubble = nil

    function typer:ShowBubble(dir, pos)
        if (not typer.bubble) then
            local bw = (typer.size and typer.size[1]) or 640
            local bh = (typer.size and typer.size[2]) or 100
            typer.bubble = createBubble(typer.x, typer.y, bw, bh, typer.layer)
        end
        showBubble(typer.bubble, dir or "left", pos or 0.5)
    end

    function typer:HideBubble()
        hideBubble(typer.bubble)
    end

    function typer:SetupPortrait()
        local portrait = typer.portrait
        if (not portrait or not portrait.image) then return end

        if (#portrait.files == 0) then
            portrait.active = false
            portrait.image.visible = false
            if (portrait.offset_applied) then
                typer.x = typer.x - 70
                portrait.offset_applied = false
            end
            return
        end

        if (not portrait.offset_applied) then
            typer.x = typer.x + 70
            portrait.offset_applied = true
        end

        portrait.active = true
        portrait.image:MoveTo(typer.x - 70, typer.y + 55)
        portrait.image:Scale(portrait.scale[1], portrait.scale[2])
        portrait.image:SetAnimation(portrait.files, portrait.interval, portrait.mode)
        portrait.image:Set(portrait.files[1])
        portrait.image.visible = true
    end

    function typer:RemovePortrait()
        local portrait = typer.portrait
        if (not portrait) then return end
        portrait.active = false
        portrait.files = {}
        if (portrait.image) then
            portrait.image.visible = false
        end
        if (portrait.offset_applied) then
            typer.x = typer.x - 70
            portrait.offset_applied = false
        end
    end

    local style = {
        font = "determination_mono.ttf",
        fontsize = 27,
        color = {1, 1, 1},
        alpha = 1,
        outline = nil,
        scale = 1,
        effect = {},
    }

    local builder = {}

    function builder:addText(text)
        local chars = splitChars(text)
        for _, char in ipairs(chars) do
            table.insert(typer.queue, {
                type = "letter",
                char = char,
                font = style.font,
                fontsize = style.fontsize,
                color = {style.color[1], style.color[2], style.color[3]},
                alpha = style.alpha,
                outline = style.outline,
                scale = style.scale,
                effect = style.effect,
                skip = false,
            })
        end
    end

    function builder:addSkipText(text)
        local chars = splitChars(text)
        for _, char in ipairs(chars) do
            table.insert(typer.queue, {
                type = "letter",
                char = char,
                font = style.font,
                fontsize = style.fontsize,
                color = {style.color[1], style.color[2], style.color[3]},
                alpha = style.alpha,
                outline = style.outline,
                scale = style.scale,
                effect = style.effect,
                skip = true,
            })
        end
    end

    function builder:setFont(name)
        style.font = name
        if (typer.bondfont) then
            typer.bondfont.engfont.font = name
            typer.bondfont.non_engfont.font = name
            typer.bondfont.engfunc = function() end
            typer.bondfont.non_engfunc = function() end
        end
    end

    function builder:setWaitTime(time)
        table.insert(typer.queue, {
            type = "wait",
            time = time,
        })
    end

    function builder:setSpeed(interval)
        style.speed = interval
        table.insert(typer.queue, {
            type = "speed",
            interval = interval,
        })
    end

    function builder:setEffect(name, intensity)
        style.effect = {name = name, intensity = intensity or 1}
    end

    function builder:setColor(r, g, b)
        style.color = normalizeColor(r, g, b)
    end

    function builder:setColorHEX(hex)
        local c = hexToColor(hex)
        if (c) then
            style.color = c
        end
    end

    function builder:setOutline(r, g, b, a, w)
        style.outline = {r, g, b, a, w}
    end

    function builder:setVoices(voices)
        if (type(voices) == "string") then
            voices = {voices}
        end
        table.insert(typer.queue, {
            type = "voices",
            voices = voices,
        })
    end

    function builder:setPortrait(frames, interval, mode)
        if (frames) then
            if (type(frames) == "string") then frames = {frames} end
            typer.portrait.files = frames
            typer.portrait.interval = interval or (1 / 30)
            typer.portrait.mode = mode or "looponce"
            typer:SetupPortrait()
        end
    end

    function builder:removePortrait()
        typer:RemovePortrait()
    end

    function builder:nextSentence()
        table.insert(typer.queue, {type = "break"})
        style.effect = {}
        style.color = {1, 1, 1}
        style.outline = nil
        style.scale = 1
    end

    function builder:showBubble(visible, dir, pos)
        if (visible) then
            typer:ShowBubble(dir, pos)
        else
            typer:HideBubble()
        end
    end

    local ok, err = pcall(fn, builder)
    if (not ok) then
        print("[SText] builder error: " .. tostring(err))
    end

    local current_font = getFont(typer.font, typer.fontsize)

    function typer:Reset()
        for i = #typer.letters, 1, -1 do
            local letter = typer.letters[i]
            table.remove(typer.letters, i)

            if (letter and letter.text_obj and letter.font) then
                releaseTextObject(letter.font, letter.text)
            end
            letter = nil
        end

        typer.letters = {}
        typer.letter_count = 0
        typer.max_letters = 1000

        typer.pos = {
            offset = {0, 0},
            relative = {0, 0}
        }
        typer.effect = {}
        typer._star_padding_active = false
        typer._last_letter_char = nil
        typer._last_letter_wide = false

        typer.waiting_for_confirm = false
    end

    function typer:MoveTo(x, y)
        typer.x = x
        typer.y = y
    end

--- Pixel width of the widest line typed out so far, ignoring `typer.x`.
--- Only letters that already exist are measured, so it grows while typing.
    function typer:GetWidth()
        local letters = typer.letters
        if (not letters or #letters == 0) then return 0 end

        local widest, line_right, prev_right, left = 0, 0, nil, nil
        for _, letter in ipairs(letters) do
            local x = letter.x or 0
            local right = x + (letter.width or 0) * (letter.scale or 1)
            if (left == nil or x < left) then left = x end
            if (prev_right and right < prev_right) then
                if (line_right > widest) then widest = line_right end
                line_right = 0
            end
            if (right > line_right) then line_right = right end
            prev_right = right
        end
        if (line_right > widest) then widest = line_right end

        left = left or 0
        if (widest <= left) then return 0 end
        return widest - left
    end

--- Pixel height of every line typed out so far, ignoring `typer.y`.
--- Includes the `\n` / auto-wrap line gaps and each glyph's own `scale`.
    function typer:GetHeight()
        local letters = typer.letters
        if (not letters or #letters == 0) then return 0 end

        local top, bottom = nil, nil
        for _, letter in ipairs(letters) do
            local y = letter.y or 0
            local font = letter.font
            local h = ((font and font.getHeight) and font:getHeight() or 0) * (letter.scale or 1)
            if (top == nil or y < top) then top = y end
            if (bottom == nil or (y + h) > bottom) then bottom = y + h end
        end
        if (top == nil) then return 0 end
        return (bottom or 0) - top
    end

--- Both measurements in one call, returned as two numbers: width, height.
    function typer:GetLettersSize()
        return typer:GetWidth(), typer:GetHeight()
    end

    function typer:UseBondFont(config)
        typer.bondfont = config
        typer.use_bondfont = true
    end

    function typer:Destroy()
        typer:Reset()
        removeBubble(typer.bubble)
        typer.bubble = nil
        if (typer.portrait and typer.portrait.image) then
            typer.portrait.image:Destroy()
            typer.portrait.image = nil
        end

        Layers.remove(typer)
        for i = #typers.insts, 1, -1 do
            if (typers.insts[i] == typer) then
                table.remove(typers.insts, i)
                break
            end
        end

        if (typer._onComplete and type(typer._onComplete) == "function") then
            typer._onComplete()
        end
    end

    function typer:Remove()
        typer:Destroy()
    end

    function typer:Update(dt)
        typer.time = typer.time + dt

        if (typer.waiting_for_confirm) then
            local should_advance = false
            if (typer.mode == "none") then
                should_advance = true
            elseif (Controller.GetState("confirm") == 1) then
                should_advance = true
            end
            if (should_advance) then
                for i = #typer.letters, 1, -1 do
                    local letter = typer.letters[i]
                    table.remove(typer.letters, i)
                    if (letter and letter.text_obj and letter.font) then
                        releaseTextObject(letter.font, letter.text)
                    end
                end
                typer.letters = {}
                typer.letter_count = 0
                typer.pos = {
                    offset = {0, 0},
                    relative = {0, 0}
                }

                typer.waiting_for_confirm = false
                typer.interval = typer.dint
                typer.time = 0
                typer.waittime = 0
                typer._star_padding_active = false
                typer._last_letter_char = nil
                typer._last_letter_wide = false

                if (typer.queue_index > #typer.queue) then
                    typer:Destroy()
                end
            end
            return
        end

        if (typer.mode ~= "none" and Controller.GetState("cancel") == 1 and typer.skip.canskip) then
            typer.skip.skipping = true
        end

        if (typer.skip.skipping) then
            typer.waittime = 0
            if (typer.time < typer.interval) then
                typer.time = typer.interval
            end
        end

        if (typer.waittime > 0) then
            typer.waittime = typer.waittime - dt
            if (typer.waittime <= 0) then
                typer.waittime = 0
                typer.time = typer.interval
            end
        elseif (typer.time >= typer.interval and typer.queue_index <= #typer.queue) then
            repeat
                typer.interval = typer.dint
                local item = typer.queue[typer.queue_index]

                if (item.type == "letter") then
                    local char = item.char
                    local row = wrap.line_height(typer, getFont)

                    if (char == " " or char == "\n" or char == "\t") then
                        local space_font = getFont(item.font, item.fontsize)
                        if (char == "\n") then
                            typer.pos.offset[1] = 0
                            typer.pos.offset[2] = typer.pos.offset[2] + row + 4
                        elseif (char == "\t") then
                            typer.pos.offset[1] = typer.pos.offset[1] + space_font:getWidth("    ")
                        else
                            local is_star_padding_space = typer._star_padding_active and char == " "
                            local max_width = (typer.size and typer.size[1]) or 640
                            local word_width = 0
                            if (typer.auto_wrap and not is_star_padding_space and max_width > 0) then
                                word_width = queued_word_width(typer, typer.queue_index + 1)
                            end

                            if (word_width > 0 and typer.pos.offset[1] > 0 and typer.pos.offset[1] + space_font:getWidth(" ") + word_width > max_width) then
                                typer.pos.offset[1] = 0
                                typer.pos.offset[2] = typer.pos.offset[2] + row
                            else
                                typer.pos.offset[1] = typer.pos.offset[1] + space_font:getWidth(" ")
                            end
                        end
                        typer._last_letter_char = char
                        typer._last_letter_wide = false
                        if (char == "\n") then typer._star_padding_active = false end
                        typer.queue_index = typer.queue_index + 1

                    else
                        if (typer.voices and #typer.voices > 0 and not typer.skip.skipping) then
                            Audio.PlaySound("/Voices/" .. typer.voices[math.random(#typer.voices)])
                        end

                        local letter_font = getFont(item.font, item.fontsize)

                        if (typer.auto_wrap and not typer._star_padding_active) then
                            local max_width = (typer.size and typer.size[1]) or 640
                            local wrapped = false
                            if (max_width > 0 and typer.pos.offset[1] > 0) then
                                local prev = typer._last_letter_char
                                local at_word_start = prev == nil or prev == " " or prev == "\n" or prev == "\t" or typer._last_letter_wide
                                if (not wrap.is_wide(char) and at_word_start) then
                                    local word_width = queued_word_width(typer, typer.queue_index)
                                    if (word_width > 0 and typer.pos.offset[1] + word_width > max_width) then
                                        typer.pos.offset[1] = 0
                                        typer.pos.offset[2] = typer.pos.offset[2] + row
                                        wrapped = true
                                    end
                                end
                                if (not wrapped) then
                                    local advance = wrap.advance(typer, char, getFont, letter_font)
                                    if (typer.pos.offset[1] + advance > max_width) then
                                        typer.pos.offset[1] = 0
                                        typer.pos.offset[2] = typer.pos.offset[2] + row
                                    end
                                end
                            end
                        end

                        if (typer.bondfont and typer.use_bondfont) then
                            local byte = char:sub(1, 1)
                            letter_font = typers.BondFont(byte,
                                typer.bondfont.engfont,
                                typer.bondfont.non_engfont,
                                typer.bondfont.engfunc,
                                typer.bondfont.non_engfunc
                            ) or letter_font
                        end

                        local new_index = #typer.letters + 1
                        typer.letters[new_index] = {
                            text = char,
                            text_obj = getTextObject(letter_font, char),
                            font = letter_font,
                            x = typer.pos.offset[1] + typer.pos.relative[1],
                            y = typer.pos.offset[2] + typer.pos.relative[2],
                            width = letter_font:getWidth(char),
                            scale = typer.scale,

                            color = {item.color[1], item.color[2], item.color[3]},
                            alpha = item.alpha,
                            outline = item.outline,
                            effect = item.effect,
                        }

                        typer.pos.offset[1] = typer.pos.offset[1] + typer.letters[new_index].width * (typer.scale or 1)
                        typer.letter_count = typer.letter_count + 1
                        typer._last_letter_char = char
                        typer._last_letter_wide = wrap.is_wide(char)
                        typer._star_padding_active = (typer.letter_count == 1 and char == "*")

                        if (typer.portrait and typer.portrait.active and typer.portrait.image) then
                            local panim = typer.portrait.image.animation
                            if (panim and #panim.textures > 0) then
                                panim.time = 0
                                panim.frame = 1
                                panim.done = false
                            end
                        end

                        typer.queue_index = typer.queue_index + 1
                        typer.time = 0
                    end

                elseif (item.type == "voices") then
                    if (type(item.voices) == "table") then
                        typer.voices = item.voices
                    end
                    typer.queue_index = typer.queue_index + 1

                elseif (item.type == "wait") then
                    if (typer.skip.skipping) then
                        typer.queue_index = typer.queue_index + 1
                    else
                        typer.waittime = item.time
                        typer.queue_index = typer.queue_index + 1
                        break
                    end

                elseif (item.type == "speed") then
                    typer.dint = item.interval
                    typer.interval = item.interval
                    typer.queue_index = typer.queue_index + 1
                    typer.time = 0

                elseif (item.type == "break") then
                    typer.queue_index = typer.queue_index + 1
                    typer.waiting_for_confirm = true
                    typer.time = 0
                    break
                end

            until (not typer.skip.skipping or typer.queue_index > #typer.queue or typer.waiting_for_confirm)
        end

        if (typer.queue_index > #typer.queue and not typer.waiting_for_confirm) then
            typer.waiting_for_confirm = true
        end
    end

    function typer:Draw()
        local letters = typer.letters
        if (not letters) or (#letters == 0) then return end

--- SText falls back to the typer-wide scale when a letter carries none,
--- so both the draw and the bounds measurement go through this.
---@param letter table
---@return number
        local function scale_of(letter)
            return letter.scale or typer.scale or 1
        end

--- `ox` / `oy` shift every letter: the shader pass draws the text at
--- -x, -y inside its own canvas, every other path passes 0, 0.
---@param ox number
---@param oy number
        local function emit(ox, oy)
            for i = 1, #letters do
                local letter = letters[i]
                local font = getFont(typer.font, typer.fontsize)
                local effect = letter.effect

                local eff_x, eff_y = 0, 0
                local draw_scale = scale_of(letter)

                if (effect.name == "shake") then
                    local int = (effect.intensity or 1)
                    eff_x = math.random(-int, int)
                    eff_y = math.random(-int, int)
                elseif (effect.name == "rotate") then
                    local int = (effect.intensity or 1)
                end

                local main_x = typer.x + letter.x + eff_x + ox
                local main_y = typer.y + letter.y + eff_y + oy
                SE.graphics.setFont(font)
                if (letter.outline) then
                    local ol = letter.outline
                    local t = ol[5] or 1
                    local s = draw_scale
                    SE.graphics.setColor(ol[1], ol[2], ol[3], ol[4])
                    SE.graphics.draw(letter.text_obj, main_x - t, main_y,      0, s, s)
                    SE.graphics.draw(letter.text_obj, main_x + t, main_y,      0, s, s)
                    SE.graphics.draw(letter.text_obj, main_x,      main_y - t, 0, s, s)
                    SE.graphics.draw(letter.text_obj, main_x,      main_y + t, 0, s, s)
                    SE.graphics.draw(letter.text_obj, main_x - t, main_y - t,  0, s, s)
                    SE.graphics.draw(letter.text_obj, main_x - t, main_y + t,  0, s, s)
                    SE.graphics.draw(letter.text_obj, main_x + t, main_y - t,  0, s, s)
                    SE.graphics.draw(letter.text_obj, main_x + t, main_y + t,  0, s, s)
                end
                SE.graphics.setColor(letter.color[1], letter.color[2], letter.color[3], letter.alpha)
                SE.graphics.draw(letter.text_obj, main_x, main_y, 0, draw_scale, draw_scale)
            end
        end

        render.draw(emit, function ()
            local bx, by, bw, bh = render.letter_bounds(letters, {scale_of = scale_of})
            return typer.x + bx, typer.y + by, bw, bh
        end, typer.stencils, typer.shaders)
    end

    render.install(typer)
    Layers.add(typer)
    table.insert(typers.insts, typer)
    return typer
end

function typers.Update(dt)
    local insts = typers.insts
    for i = #insts, 1, -1 do
        local typer = insts[i]
        if (typer and typer.Update) then
            typer:Update(dt)
        end
    end
end

function typers.ClearCache()
    for _, cache_entry in pairs(text_cache) do
        if (cache_entry and cache_entry.text_obj and cache_entry.text_obj.release) then
            cache_entry.text_obj:release()
        end
    end
    text_cache = {}
    fonts_cache = {}
end

return typers
