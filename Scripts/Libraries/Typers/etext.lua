--- EText: types sentences one character at a time, styling inline with [tag]
local render = require("Scripts.Libraries.Typers.render")
local wrap = require("Scripts.Libraries.Typers.wrap")

local STOPS = {[" "] = true, ["\n"] = true, ["\t"] = true}

--- Tags carry no width: jump over a whole `[tag]` so one sitting between a space
--- and the next word does not make that word invisible to the wrap check.
---@param text string
---@param index number
---@return number|nil
local function skip_tag(text, index)
    if (text:sub(index, index) ~= "[") then return nil end

    local close = text:find("]", index, true)
    if (not close) then return nil end

    return close + 1
end

--- A Latin word begins at `index` when the previous byte is absent, whitespace,
--- a closed `[tag]`, or a trailing multi-byte byte (so Latin after CJK starts a
--- word).
---@param text string
---@param index number
---@return boolean
local function is_word_start(text, index)
    if (index <= 1) then return true end

    local prev = text:sub(index - 1, index - 1)
    local value = string.byte(prev)
    if (not value or value > 127) then return true end
    if (prev == " " or prev == "\n" or prev == "\t" or prev == "]") then return true end
    return false
end

---@class Typers.ETextModule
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

local function hasStarPrefix(sentence)
    return type(sentence) == "string" and sentence:sub(1, 1) == "*"
end

local function normalizeStarPrefix(sentence)
    if type(sentence) ~= "string" then
        return sentence
    end

    if sentence:sub(1, 1) == "*" and sentence:sub(1, 2) ~= "* " then
        return "* " .. sentence:sub(2)
    end

    return sentence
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

function typers.TextureFont(path, width, height, amount, real_pattern)
    local font = {}

    return font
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

--- Apply one [tag]; returns true when the tag was recognized.
---@param typer table
---@param tag_name table
---@param tag_value table
---@return boolean
local function applyTag(typer, tag_name, tag_value)
    tag_name = tag_name:lower()
    if (tag_name == "wait" and tag_value) then
        local val = tonumber(tag_value)
        if (val) then
            if (not typer.skip.skipping) then
                typer.waittime = val
                typer.cantype = false
            end
        end
        return true
    elseif (tag_name == "speed" and tag_value) then
        local val = tonumber(tag_value)
        if (val) then
            typer.dint = val
            typer.interval = val
        end
        return true
    elseif (tag_name == "colorrgb" and tag_value) then
        local r_str, g_str, b_str = tag_value:match("([%d%.]+),%s*([%d%.]+),%s*([%d%.]+)")
        if (r_str) then
            local r_num = tonumber(r_str)
            local g_num = tonumber(g_str)
            local b_num = tonumber(b_str)
            if (r_num > 1 or g_num > 1 or b_num > 1) then
                typer.color = {r_num / 255, g_num / 255, b_num / 255}
            else
                typer.color = {r_num, g_num, b_num}
            end
        end
        return true
    elseif (tag_name == "colorhex" and tag_value) then
        local hex = tag_value:gsub("#", "")
        if (#hex >= 6) then
            local r = tonumber(hex:sub(1, 2), 16) / 255
            local g = tonumber(hex:sub(3, 4), 16) / 255
            local b = tonumber(hex:sub(5, 6), 16) / 255
            if (r and g and b) then
                typer.color = {r, g, b}
            end
        end
        return true
    elseif (tag_name == "font" and tag_value) then
        typer.font = tag_value
        typer.use_bondfont = false
        return true
    elseif (tag_name == "size" and tag_value) then
        typer:SetFontSize(tag_value)
        return true
    elseif (tag_name == "effect" and tag_value) then
        local name, intensity = tag_value:match("([^,]+),%s*(.+)")
        if (name) then
            typer.effect = {
                name = name,
                intensity = tonumber(intensity) or 1
            }
        end
        return true
    elseif (tag_name == "outline" and tag_value) then
        local r, g, b, a, w = tag_value:match("(%d+),%s*(%d+),%s*(%d+),%s*(%d+),%s*(%d+)")
        if (r) then
            typer.outline = {tonumber(r), tonumber(g), tonumber(b), tonumber(a), tonumber(w)}
        end
        return true
    elseif (tag_name == "voice" and tag_value) then
        local voice = tag_value:match("^%s*(.-)%s*$")
        if (voice and voice ~= "") then
            typer.voices = {voice}
        end
        return true
    elseif (tag_name == "skip") then
        typer.skip.skipping = true
        return true
    elseif (tag_name == "noskip") then
        typer.skip.canskip = false
    elseif (tag_name == "next") then
        typer.pending_next = true
        return true
    elseif (tag_name == "showbubble" and tag_value) then
        local dir, pos = tag_value:match("([^,]+),%s*(.+)")
        if (dir) then
            typer:ShowBubble(dir, tonumber(pos) or 0.5)
        end
        return true
    elseif (tag_name == "hidebubble") then
        typer:HideBubble()
        return true
    elseif (tag_name == "portrait") then
        if (tag_value) then
            local lower = tag_value:lower()
            if (lower == "remove" or lower == "hide" or lower == "clear" or lower == "none") then
                typer:RemovePortrait()
            else
                local frames_part = tag_value
                local interval = nil
                local mode = nil

                local pipe_pos = tag_value:find("|", 1, true)
                if (pipe_pos) then
                    frames_part = tag_value:sub(1, pipe_pos - 1)
                    local rest = tag_value:sub(pipe_pos + 1)
                    local pipe_pos2 = rest:find("|", 1, true)
                    if (pipe_pos2) then
                        interval = tonumber(rest:sub(1, pipe_pos2 - 1))
                        mode = rest:sub(pipe_pos2 + 1)
                        if (mode == "") then mode = nil end
                    else
                        interval = tonumber(rest)
                    end
                end

                local files = {}
                if (frames_part) then
                    for file in frames_part:gmatch("[^,]+") do
                        local trimmed = file:match("^%s*(.-)%s*$")
                        if (trimmed and trimmed ~= "") then
                            table.insert(files, trimmed)
                        end
                    end
                end

                if (#files > 0) then
                    typer.portrait.files = files
                    typer.portrait.interval = interval or (1 / 30)
                    typer.portrait.mode = mode or "looponce"
                    typer:SetupPortrait()
                end
            end
        end
        return true

    elseif (tag_name == "func" and tag_value) then
        local pipe_pos = tag_value:find("|", 1, true)
        local func_name, args_str
        if (pipe_pos) then
            func_name = tag_value:sub(1, pipe_pos - 1)
            args_str = tag_value:sub(pipe_pos + 1)
        else
            func_name = tag_value
            args_str = nil
        end

        local fn = nil
        if (typer.funcs and typer.funcs[func_name]) then
            fn = typer.funcs[func_name]
        else
            fn = _G[func_name]
        end

        if (type(fn) == "function") then
            if (args_str) then
                local args = {}
                for arg in args_str:gmatch("[^,]+") do
                    local trimmed = arg:match("^%s*(.-)%s*$")
                    local num = tonumber(trimmed)
                    if (num) then
                        table.insert(args, num)
                    else
                        table.insert(args, trimmed)
                    end
                end
                local ok, err = pcall(fn, unpack(args))
                if (not ok) then
                    print("[EText] func callback error: " .. tostring(err))
                end
            else
                local ok, err = pcall(fn)
                if (not ok) then
                    print("[EText] func callback error: " .. tostring(err))
                end
            end
        else
            print("[EText] function not found in typer.funcs or _G: " .. tostring(func_name))
        end
        return true
    end
    return false
end

--- Parse consecutive [tag] sequences starting at `start`; returns the new counter.
---@param typer table
---@param sentence table
---@param sentence_len number
---@param start number
local function parseTagsAt(typer, sentence, sentence_len, start)
    local counter = start
    while (counter <= sentence_len) do
        local c = sentence:sub(counter, counter)
        if (c ~= "[") then break end

        local close_pos = sentence:find("]", counter, true)
        if (not close_pos) then break end

        local tag_content = sentence:sub(counter + 1, close_pos - 1)
        counter = close_pos + 1

        local colon_pos = tag_content:find(":", 1, true)
        local tag_name, tag_value
        if (colon_pos) then
            tag_name = tag_content:sub(1, colon_pos - 1)
            tag_value = tag_content:sub(colon_pos + 1)
        else
            tag_name = tag_content
            tag_value = nil
        end

        applyTag(typer, tag_name, tag_value)
    end
    return counter
end

---@param text string|table Text with inline effect tags, or a table of lines.
---@param position number[]|nil {x, y}.
---@param layer number|nil
---@param size number[]|nil {width, height} bubble box.
---@param mode string|nil
---@return Typers.EText
function typers.New(text, position, layer, size, mode)
    local typer = {
        letters = {},
        letter_count = 0,
        max_letters = 1000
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
                t.use_bondfont = false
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

    if (type(text) == "string") then
        text = {text}
    end
    typer.texts = text
    typer.time = 0
    typer.dint = 1 / 15
    typer.interval = 1 / 15
    typer.waittime = 0
    typer.counter = 1
    typer.sentence_index = 1

    typer.pos = {
        offset = {0, 0},
        relative = {0, 0}
    }

    typer.color = (Global.GetVariable("MainColor") or {1, 1, 1})
    typer.outline = nil
    typer.alpha = 1
    typer.scale = 1
    typer.skip = {
        canskip = true,
        skipping = false,
        skipcount = 1,
        absolute = false
    }
    typer.effect = {}

    typer.voices = {"v_monster.wav"}
    typer.fontsize = 27
    typer.font = "determination_mono.ttf"
    typer.processing_special = false
    typer.has_star_prefix = false
    typer.auto_wrap = false

    typer.funcs = {}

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
    typer.pending_next = false
    typer.bubble = nil
    typer.paused = false
    typer._paused_advance = false
    typer._onCompleteList = {}
    typer._complete_fired = false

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

    function typer:Reset(pattern)
        for i = #typer.letters, 1, -1
        do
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
        typer.color = (Global.GetVariable("MainColor") or {1, 1, 1})
        typer.outline = nil
        typer.alpha = 1
        typer.scale = 1
        typer.has_star_prefix = false
        typer.skip.skipping = false
        typer.skip.absolute = false
    end

    function typer:MoveTo(x, y)
        typer.x = x
        typer.y = y
    end

    function typer:SetText(texts)
        if (type(texts) == "string") then
            texts = {texts}
        end
        typer:Reset()
        typer.texts = texts
        typer.sentence_index = 1
        typer.counter = 1
        typer.time = 0
        typer.waittime = 0
        typer.pending_next = false
        typer.paused = false
        typer._paused_advance = false
        typer._complete_fired = false
    end

--- Pause typing, skipping and advancing; the current line stays on screen.
---@return table self
    function typer:Pause()
        typer.paused = true
        typer.skip.skipping = false
        return typer
    end

--- Resume a paused typewriter. A confirm pressed while the current line was
--- already fully typed advances that line on resume.
---@return table self
    function typer:Resume()
        if (not typer.paused) then return typer end
        typer.paused = false
        if (typer._paused_advance) then
            typer._paused_advance = false
            typer.pending_next = true
        end
        return typer
    end

---@return boolean
    function typer:IsPaused()
        return typer.paused == true
    end

--- Register a callback fired once when the typewriter finishes or is destroyed.
---@param fn function
---@return table self
    function typer:OnComplete(fn)
        if (type(fn) == "function") then
            table.insert(typer._onCompleteList, fn)
        end
        return typer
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

--- Change the font size for everything typed from here on; already-typed
--- letters keep the size they were created with.
---
---@param size number|string font size in pixels; ignored when it is not a
---  positive number.
---
---NOTE: a plain `typer.fontsize = n` never reaches the bondfont entries, so
---both bondfont sizes are updated here as well.
    function typer:SetFontSize(size)
        local value = tonumber(size)
        if (not value) or (value <= 0) then return end

        rawset(typer, "fontsize", value)
        if (typer.bondfont) then
            typer.bondfont.engfont.size = value
            typer.bondfont.non_engfont.size = value
        end
    end

    function typer:UseBondFont(config)
        typer.bondfont = config
        typer.use_bondfont = true
    end

---Register a function under `name` for [func:name]; it wins over _G.
---Pass `nil` to clear. Returns the typer, so calls can be chained.
---@param name number
---@param fn function
    function typer:SetFunc(name, fn)
        if (type(name) ~= "string" or #name == 0) then return typer end
        if (fn == nil) then
            typer.funcs[name] = nil
        elseif (type(fn) == "function") then
            typer.funcs[name] = fn
        end
        return typer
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

        if (not typer._complete_fired) then
            typer._complete_fired = true
            if (typer._onComplete and type(typer._onComplete) == "function") then
                typer._onComplete()
            end
            local callbacks = typer._onCompleteList
            typer._onCompleteList = {}
            for i = 1, #callbacks do
                local ok, err = pcall(callbacks[i])
                if (not ok) then
                    print("[EText] completion callback error: " .. tostring(err))
                end
            end
        end
    end

    function typer:Remove()
        typer:Destroy()
    end

    function typer:Update(dt)
        if (typer.paused) then
            local idx = typer.sentence_index
            if (idx <= #typer.texts) then
                local sentence = typer.texts[idx]
                if (Controller.GetState("confirm") == 1 and typer.counter > #sentence) then
                    typer._paused_advance = true
                end
            end
            return
        end
        typer.time = typer.time + dt

        if (typer.mode ~= "none" and Controller.GetState("cancel") == 1 and typer.skip.canskip and typer.sentence_index <= #typer.texts) then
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
        elseif (typer.time >= typer.interval and typer.sentence_index <= #typer.texts) then
            typer.cantype = true
            typer.interval = typer.dint
            local raw_sentence = typer.texts[typer.sentence_index]
            local sentence = normalizeStarPrefix(raw_sentence)
            typer.texts[typer.sentence_index] = sentence
            typer.has_star_prefix = hasStarPrefix(sentence)
            local current_font = getFont(typer.font, typer.fontsize)
            local sentence_len = #sentence

            repeat
                local counter = typer.counter
                local byte, char_length, char = nil, nil, nil
                current_font = getFont(typer.font, typer.fontsize)

                while (counter <= sentence_len)
                do
                    local temp_char = sentence:sub(counter, counter)

                    if (temp_char == "[") then
                        counter = parseTagsAt(typer, sentence, sentence_len, counter)
                        current_font = getFont(typer.font, typer.fontsize)

                    elseif (temp_char == "^") then
                        counter = counter + 1
                        if (not typer.skip.skipping) then
                            typer.waittime = 0.3
                            typer.cantype = false
                        end
                        typer.color = {1, 1, 1}
                        typer.alpha = 1
                        typer.outline = nil
                        typer.scale = 1
                        typer.effect = {}

                    elseif (temp_char == " " or temp_char == "\n" or temp_char == "\t") then
                        local is_star_padding_space = typer.has_star_prefix and typer.letter_count <= 1 and temp_char == " "
                        counter = counter + 1
                        local row = wrap.line_height(typer, getFont)
                        local indent = wrap.hanging_indent(typer, getFont)
                        if (temp_char == "\n") then
                            typer.pos.offset[1] = 0
                            typer.pos.offset[2] = typer.pos.offset[2] + row + 4
                        elseif (temp_char == "\t") then
                            typer.pos.offset[1] = typer.pos.offset[1] + current_font:getWidth("    ")
                        else
                            local space_width = current_font:getWidth(" ")
                            local max_width = (typer.size and typer.size[1]) or 640
                            local word_width = 0
                            if (typer.auto_wrap and not is_star_padding_space and max_width > 0) then
                                word_width = wrap.word_width(typer, sentence, counter, getFont, STOPS, skip_tag)
                            end

                            if (word_width > 0 and typer.pos.offset[1] > indent and typer.pos.offset[1] + space_width + word_width > max_width) then
                                typer.pos.offset[1] = indent
                                typer.pos.offset[2] = typer.pos.offset[2] + row
                            else
                                typer.pos.offset[1] = typer.pos.offset[1] + space_width
                            end
                        end
                    else
                        break
                    end
                end

                if (counter <= sentence_len and typer.cantype) then
                    if (typer._onUpdate and type(typer._onUpdate) == "function") then typer._onUpdate() end
                    if (typer.voices and #typer.voices > 0 and not typer.skip.skipping) then
                        Audio.PlaySound("/Voices/" .. typer.voices[math.random(#typer.voices)])
                    end

                    local temp_char = sentence:sub(counter, counter)
                    if (temp_char == " " or temp_char == "\n" or temp_char == "\t") then
                        char_length = 1
                        char = temp_char
                    else
                        byte = sentence:sub(counter, counter)
                        char_length = charlen(byte)
                        char = sentence:sub(counter, counter + char_length - 1)

                        local at_star_prefix = typer.has_star_prefix and typer.letter_count <= 1
                        if (typer.auto_wrap and not at_star_prefix) then
                            local max_width = (typer.size and typer.size[1]) or 640
                            local indent = wrap.hanging_indent(typer, getFont)
                            local row = wrap.line_height(typer, getFont)
                            local wrapped = false
                            if (max_width > 0 and typer.pos.offset[1] > indent) then
                                if (not wrap.is_wide(char) and is_word_start(sentence, counter)) then
                                    local word_width = wrap.word_width(typer, sentence, counter, getFont, STOPS, skip_tag)
                                    if (word_width > 0 and typer.pos.offset[1] + word_width > max_width) then
                                        typer.pos.offset[1] = indent
                                        typer.pos.offset[2] = typer.pos.offset[2] + row
                                        wrapped = true
                                    end
                                end
                                if (not wrapped and typer.pos.offset[1] + wrap.advance(typer, char, getFont) > max_width) then
                                    typer.pos.offset[1] = indent
                                    typer.pos.offset[2] = typer.pos.offset[2] + row
                                end
                            end
                        end

                        if (typer.bondfont and typer.use_bondfont) then
                            current_font = typers.BondFont(byte,
                                typer.bondfont.engfont,
                                typer.bondfont.non_engfont,
                                typer.bondfont.engfunc,
                                typer.bondfont.non_engfunc
                            ) or typer.font
                        else
                            current_font = getFont(typer.font, typer.fontsize)
                        end
                    end

                    local text_obj = getTextObject(current_font, char)

                    local new_index = #typer.letters + 1
                    typer.letters[new_index] = {
                        text = char,
                        text_obj = text_obj,
                        font = current_font,
                        x = typer.pos.offset[1] + typer.pos.relative[1],
                        y = typer.pos.offset[2] + typer.pos.relative[2],
                        width = current_font:getWidth(char),
                        scale = typer.scale,

                        color = {typer.color[1], typer.color[2], typer.color[3]},
                        alpha = typer.alpha,
                        outline = typer.outline,
                        effect = typer.effect
                    }

                    typer.pos.offset[1] = typer.pos.offset[1] + typer.letters[new_index].width * (typer.scale or 1)
                    typer.pos.offset[2] = typer.pos.offset[2]
                    typer.letter_count = typer.letter_count + 1
                    if (typer.portrait and typer.portrait.active and typer.portrait.image) then
                        local panim = typer.portrait.image.animation
                        if (panim and #panim.textures > 0) then
                            panim.time = 0
                            panim.frame = 1
                            panim.done = false
                        end
                    end
                    typer.counter = counter + char_length
                    typer.time = 0
                    if (not typer.skip.skipping) then
                        break
                    end
                else
                    typer.counter = counter
                    break
                end
            until (typer.counter > sentence_len)
            if (typer.counter > sentence_len) then
                typer.skip.skipping = false
            end
        end
        if (typer.sentence_index <= #typer.texts) then
            if (typer.counter > #typer.texts[typer.sentence_index]) then
                typer.skip.skipping = false
                local should_advance = false
                local advance_ends_sentence = false

                if (typer.pending_next) then
                    should_advance = true
                    advance_ends_sentence = true
                elseif (typer.mode ~= "none" and Controller.GetState("confirm") == 1) then
                    should_advance = true
                end
                if (should_advance) then
                    typer.pending_next = false
                    typer:Reset()
                    if (advance_ends_sentence) then
                        typer:HideBubble()
                    end
                    typer.sentence_index = typer.sentence_index + 1
                    typer.counter = 1
                    if (typer.sentence_index > #typer.texts) then
                        typer:Destroy()
                    end
                end
            end
        end
    end

    function typer:Draw()
        local letters = typer.letters
        if (not letters) or (#letters == 0) then return end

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
                    local s = letter.scale or 1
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
                SE.graphics.draw(letter.text_obj, main_x, main_y, 0, letter.scale or 1, letter.scale or 1)
            end
        end

        render.draw(emit, function ()
            local bx, by, bw, bh = render.letter_bounds(letters)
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
