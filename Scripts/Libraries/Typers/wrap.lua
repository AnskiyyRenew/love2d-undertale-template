--- Layout math shared by the streaming typers: row metrics and the pixel width
--- of the next break unit that has not been typed yet. Every entry takes the
--- typer so a custom bondfont is honoured, and a `get_font` callback so each
--- module keeps its own font cache.
local wrap = {}

local function byte_len(char)
    local value = string.byte(char)

    if (not value or value <= 127) then return 1 end
    if (value <= 223) then return 2 end
    if (value <= 239) then return 3 end

    return 4
end

--- Whether `char` is a multi-byte glyph (CJK and other full-width scripts).
--- Those break per character instead of waiting for the next space.
---@param char string
---@return boolean
function wrap.is_wide(char)
    return byte_len(char) > 1
end

--- Height of one text row in pixels, taken from the typer's own font.
---
--- Using the font of the last typed glyph makes a CJK row collapse to the
--- height of the 13px face it was drawn with, so every row keeps using this.
---@param typer table
---@param get_font fun(name: string, size: number): love.Font
---@return number
function wrap.line_height(typer, get_font)
    local font = get_font(typer.font, typer.fontsize)
    if (font and font.getHeight) then
        return font:getHeight()
    end
    return 0
end

--- Width of the two-space hanging indent a `*` prefixed line wraps with; 0 for
--- every other sentence.
---@param typer table
---@param get_font fun(name: string, size: number): love.Font
---@return number
function wrap.hanging_indent(typer, get_font)
    if (not typer.has_star_prefix) then return 0 end

    local bond = typer.bondfont
    local font
    if (bond and typer.use_bondfont and bond.engfont) then
        font = get_font(bond.engfont.font, bond.engfont.size)
    else
        font = get_font(typer.font, typer.fontsize)
    end
    if (font and font.getWidth) then
        return font:getWidth("  ")
    end
    return 0
end

--- Pixels the pen gains after `char` is placed, bondfont scale and padding
--- included.
---
--- The bondfont callbacks rewrite `scale`, `relative` and `offset` on the
--- typer, so they are run inside a save / restore pair and the pen is left
--- exactly where the caller handed it over. That lets this run ahead of the
--- glyphs on screen.
---
---@param typer table
---@param char string
---@param get_font fun(name: string, size: number): love.Font
---@param base_font love.Font|nil Font to measure with when no bondfont applies.
---@return number
function wrap.advance(typer, char, get_font, base_font)
    local bond = typer.bondfont

    if (bond and typer.use_bondfont and bond.engfont and bond.non_engfont) then
        local wide = (byte_len(char) > 1)
        local config = wide and bond.non_engfont or bond.engfont
        local font = get_font(config.font, config.size)
        local callback = wide and bond.non_engfunc or bond.engfunc

        local scale = typer.scale
        local offset_x = typer.pos.offset[1]
        local relative_x, relative_y = typer.pos.relative[1], typer.pos.relative[2]

        if (type(callback) == "function") then callback() end

        local advance = (font:getWidth(char) * (typer.scale or 1)) + (typer.pos.offset[1] - offset_x)

        typer.scale = scale
        typer.pos.offset[1] = offset_x
        typer.pos.relative[1], typer.pos.relative[2] = relative_x, relative_y

        return advance
    end

    local font = base_font or get_font(typer.font, typer.fontsize)
    return font:getWidth(char) * (typer.scale or 1)
end

--- Width of the next break unit starting at `index`, stopping at the first
--- character present in `stops` (or after one wide glyph).
---
--- A Latin word stays whole so it moves to the next row unbroken; a multi-byte
--- glyph is a break unit on its own so a CJK run wraps character by character
--- instead of being kicked to the next row as one solid word. A Latin word also
--- ends at the first wide glyph, letting mixed text break between scripts.
---
--- `skip` may jump over inline markup: returning the index just past the markup
--- keeps a tag between a space and the next word from hiding that word, and
--- keeps zero-width markers out of the sum.
---
---@param typer table
---@param text string
---@param index number
---@param get_font fun(name: string, size: number): love.Font
---@param stops table<string, boolean>
---@param skip fun(text: string, index: number): number|nil
---@return number width
function wrap.word_width(typer, text, index, get_font, stops, skip)
    local total = 0
    local i = index
    local length = #text
    local started = false

    while (i <= length) do
        local char = text:sub(i, i)
        if (stops[char]) then break end

        local jumped = (skip and skip(text, i)) or 0
        if (jumped > i) then
            i = jumped
        else
            local size = byte_len(char)
            if (size > 1) then
                if (started) then break end
                return total + wrap.advance(typer, text:sub(i, i + size - 1), get_font)
            end
            total = total + wrap.advance(typer, text:sub(i, i + size - 1), get_font)
            started = true
            i = i + size
        end
    end

    return total
end

return wrap
