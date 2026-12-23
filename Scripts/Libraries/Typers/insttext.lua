--- InstText: draws the whole text instantly, no typing animation. Splits ASCII and
local render = require("Scripts.Libraries.Typers.render")
local wrap = require("Scripts.Libraries.Typers.wrap")

---@class Typers.InstTextModule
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

--- Text objects are shared by every instance with the same font + char, so only
--- release and evict the cache entry once the last reference is gone.
---@param font table
---@param char string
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

---@param text string|table Text, or a table whose first entry is used.
---@param position number[]|nil {x, y}; defaults to the canvas centre.
---@param layer number|nil
---@param size number[]|nil {width, height} wrap box.
---@return Typers.InstText
function typers.New(text, position, layer, size)
    local typer = {}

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
                if (t.Rebuild) then t:Rebuild() end
            elseif k == "fontsize" then
                rawset(t, k, v)
                if (t.bondfont) then
                    t.bondfont.engfont.size = v
                    t.bondfont.non_engfont.size = v
                    t.bondfont.engfunc = function() end
                    t.bondfont.non_engfunc = function() end
                end
                if (t.Rebuild) then t:Rebuild() end
            else
                rawset(t, k, v)
            end
        end
    })

    if (type(text) == "table") then
        text = text[1]
    end
    typer.text = tostring(text or "")
    typer.x = (position and position[1]) or 320
    typer.y = (position and position[2]) or 240
    typer._layer_value = (layer or 0)
    typer.size = (size or {640, 0})

    typer.bondfont = {
        engfont = {font = "determination_mono.ttf", size = 27},
        non_engfont = {font = "simsun.ttc", size = 13},
        engfunc = function()
            typer.scale = 1
        end,
        non_engfunc = function()
            typer.scale = 2
        end
    }

    typer.color = (Global.GetVariable("MainColor") or {1, 1, 1})
    typer.alpha = 1
    typer.scale = 1
    typer.outline = nil
    typer.align = "left"
    typer.effect = {}
    typer.auto_wrap = false

    local function rebuildLetters()
        if (typer.letters) then
            for _, letter in ipairs(typer.letters) do
                if (letter.font and letter.char) then
                    releaseTextObject(letter.font, letter.char)
                end
            end
        end

        typer.letters = {}
        typer.lines = {}
        typer.has_star_prefix = (typer.text:sub(1, 1) == "*")
        local offset_x = 0
        local offset_y = 0
        local relative_x = 0
        local relative_y = 0
        local line_start = 1
        local i = 1
        local prev_was_wide = false
        local star_padding_open = typer.has_star_prefix
        local row_height = getFont(typer.bondfont.engfont.font, typer.bondfont.engfont.size):getHeight()

--- Close the line being built and move the pen down one row.
        local function endLine()
            local line_width = offset_x
            for j = line_start, #typer.letters do
                typer.letters[j].line_width = line_width
            end
            line_start = #typer.letters + 1
            offset_x = 0
            offset_y = offset_y + row_height
        end

--- Box width in pixels; 0 (or auto_wrap off) means "never wrap".
---@return number
        local function wrapWidth()
            if (not typer.auto_wrap) then return 0 end
            return (typer.size and typer.size[1]) or 640
        end

--- Width of the next break unit starting at `from`: a Latin word stays whole,
--- a multi-byte glyph is one unit on its own.
---@param from number
---@return number
        local function unitWidth(from)
            local total = 0
            local j = from
            local started = false
            while (j <= #typer.text) do
                local b = typer.text:sub(j, j)
                local l = charlen(b)
                local c = typer.text:sub(j, j + l - 1)
                if (c == " " or c == "\n" or c == "\t") then break end

                if (l > 1) then
                    if (started) then break end
                    if (typer.bondfont) then typer.bondfont.non_engfunc() end
                    local font = getFont(typer.bondfont.non_engfont.font, typer.bondfont.non_engfont.size)
                    return total + font:getWidth(c) * typer.scale + 4
                end

                if (typer.bondfont) then typer.bondfont.engfunc() end
                local font = getFont(typer.bondfont.engfont.font, typer.bondfont.engfont.size)
                total = total + font:getWidth(c) * typer.scale
                started = true
                j = j + l
            end
            return total
        end

        while (i <= #typer.text) do
            local byte = typer.text:sub(i, i)
            local len = charlen(byte)
            local char = typer.text:sub(i, i + len - 1)
            local max_width = wrapWidth()
            local is_star_padding = star_padding_open and char == " "
            local at_star_prefix = star_padding_open
            if (star_padding_open and char ~= " " and not (i == 1 and char == "*")) then
                star_padding_open = false
            end

            local space_wrap = false
            if (max_width > 0 and typer.auto_wrap and char == " " and not is_star_padding and offset_x > 0) then
                local space_font = getFont(typer.bondfont.engfont.font, typer.bondfont.engfont.size)
                local space_w = space_font:getWidth(" ")
                local word_w = unitWidth(i + 1)
                if (word_w > 0 and offset_x + space_w + word_w > max_width) then
                    space_wrap = true
                end
            end

            if (char == "\n") then
                endLine()
                prev_was_wide = false
                i = i + 1
            elseif (space_wrap) then
                endLine()
                prev_was_wide = false
                i = i + 1
            elseif (len == 1) then
                if (typer.bondfont) then
                    typer.bondfont.engfunc()
                end
                local font = getFont(typer.bondfont.engfont.font, typer.bondfont.engfont.size)
                relative_y = 0
                local w = font:getWidth(char) * typer.scale
                if (typer.auto_wrap and not at_star_prefix and char ~= " " and max_width > 0 and offset_x > 0) then
                    if (prev_was_wide) then
                        local word_w = unitWidth(i)
                        if (word_w > 0 and offset_x + word_w > max_width) then
                            endLine()
                        end
                    end
                    if (offset_x > 0 and offset_x + w > max_width) then
                        endLine()
                    end
                end
                table.insert(typer.letters, {
                    char = char,
                    font = font,
                    text_obj = getTextObject(font, char),
                    x = offset_x + relative_x,
                    y = offset_y + relative_y,
                    width = w,
                    scale = typer.scale,
                    color = {typer.color[1], typer.color[2], typer.color[3]},
                    alpha = typer.alpha,
                    outline = typer.outline,
                    effect = typer.effect,
                    line_width = 0,
                })
                offset_x = offset_x + w
                prev_was_wide = false
                i = i + 1
            else
                if (typer.bondfont) then
                    typer.bondfont.non_engfunc()
                end
                local font = getFont(typer.bondfont.non_engfont.font, typer.bondfont.non_engfont.size)
                relative_x = 0
                relative_y = 4
                local w = font:getWidth(char) * typer.scale
                if (typer.auto_wrap and not at_star_prefix and max_width > 0 and offset_x > 0 and offset_x + w + 4 > max_width) then
                    endLine()
                end
                offset_x = offset_x + 2
                table.insert(typer.letters, {
                    char = char,
                    font = font,
                    text_obj = getTextObject(font, char),
                    x = offset_x + relative_x,
                    y = offset_y + relative_y,
                    width = w,
                    scale = typer.scale,
                    color = {typer.color[1], typer.color[2], typer.color[3]},
                    alpha = typer.alpha,
                    outline = typer.outline,
                    effect = typer.effect,
                    line_width = 0,
                })
                offset_x = offset_x + w + 2
                prev_was_wide = true
                i = i + len
            end
        end
        if (line_start <= #typer.letters) then
            local line_width = offset_x
            for j = line_start, #typer.letters do
                typer.letters[j].line_width = line_width
            end
        end
    end

    function typer:UseBondFont(config)
        typer.bondfont = config
        rebuildLetters()
    end

    rebuildLetters()

    local function alignOffset(line_width)
        if (typer.align == "center") then
            return -line_width / 2
        elseif (typer.align == "right") then
            return -line_width
        end
        return 0
    end

    render.install(typer)

    typer.draw_func = function()
        local letters = typer.letters
        if (not letters) or (#letters == 0) then return end

--- `ox` / `oy` shift every letter: the shader pass draws the text at
--- -x, -y inside its own canvas, every other path passes 0, 0.
---@param ox number
---@param oy number
        local function emit(ox, oy)
            for _, letter in ipairs(letters) do
                local eff_x, eff_y = 0, 0

                if (letter.effect and letter.effect.name == "shake") then
                    local int = (letter.effect.intensity or 1)
                    eff_x = math.random(-int, int)
                    eff_y = math.random(-int, int)
                end

                local align_x = alignOffset(letter.line_width)
                local main_x = typer.x + letter.x + align_x + eff_x + ox
                local main_y = typer.y + letter.y + eff_y + oy

                SE.graphics.setFont(letter.font)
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
                SE.graphics.setColor(typer.color[1], typer.color[2], typer.color[3], typer.alpha)
                SE.graphics.draw(letter.text_obj, main_x, main_y, 0, letter.scale or 1, letter.scale or 1)
            end
        end

        render.draw(emit, function ()
            local bx, by, bw, bh = render.letter_bounds(letters, {align = alignOffset})
            return typer.x + bx, typer.y + by, bw, bh
        end, typer.stencils, typer.shaders)
    end

    typer.external_entry = Layers.add_external(typer.draw_func, typer.layer)

    function typer:SetAlign(mode)
        typer.align = mode or "left"
    end

    function typer:SetText(new_text)
        if (type(new_text) == "table") then
            new_text = new_text[1]
        end
        typer.text = tostring(new_text or "")
        rebuildLetters()
    end

    function typer:Rebuild()
        rebuildLetters()
    end

--- Pixel width of the widest line, ignoring `typer.x`. Each letter stores
--- the total width of its own line in `line_width`.
---@return number
    function typer:GetWidth()
        local letters = typer.letters
        if (not letters or #letters == 0) then return 0 end

        local widest = 0
        for _, letter in ipairs(letters) do
            local w = letter.line_width or 0
            if (w > widest) then widest = w end
        end
        return widest
    end

--- Pixel height of every line, ignoring `typer.y`. Includes the `\n` /
--- auto-wrap line gaps and each glyph's own `scale`.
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

    function typer:SetColor(r, g, b)
        typer.color = {r, g, b}
    end

    function typer:Destroy()
        if (typer._destroyed) then return end
        typer._destroyed = true

        if (typer.external_entry) then
            Layers.remove_external(typer.external_entry)
            typer.external_entry = nil
        end
        if (typer.letters) then
            for _, letter in ipairs(typer.letters) do
                if (letter.font and letter.char) then
                    releaseTextObject(letter.font, letter.char)
                end
            end
            typer.letters = nil
        end
        for i = #typers.insts, 1, -1 do
            if (typers.insts[i] == typer) then
                table.remove(typers.insts, i)
                break
            end
        end
    end

    function typer:Remove()
        typer:Destroy()
    end

    table.insert(typers.insts, typer)
    return typer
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
