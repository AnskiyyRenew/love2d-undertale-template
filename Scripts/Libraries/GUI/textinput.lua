--- GUI TextInput - editable single-line text field

local primitives = require((...):match("(.-)[^%.]+$") .. "primitives")
local Label      = require((...):match("(.-)[^%.]+$") .. "label")

---@class GUI.TextInput
---@field x number
---@field y number
---@field w number
---@field h number
---@field thickness number
---@field placeholder string
---@field maxLen number
---@field fontSize number
---@field layer number
---@field text string
---@field focused boolean
---@field onSubmit (fun(text: string): any)|nil
local TextInput = {}
TextInput.__index = TextInput

local BORDER_COLOR = {1, 1, 1}
local FOCUS_COLOR  = {1, 1, 0}
local PLACEHOLDER_COLOR = {0.5, 0.5, 0.5}
local TEXT_PAD = 6
local CURSOR_W = 2
local FONT_H   = 27
local BLINK_PERIOD = 30

--- Count UTF-8 codepoints (not bytes). Used for maxLen.
---@param s table
local function charCount(s)
    local count, i = 0, 1
    while (i <= #s) do
        local b = s:byte(i)
        if (b < 0x80) then i = i + 1
        elseif (b < 0xC0) then i = i + 1
        elseif (b < 0xE0) then i = i + 2
        elseif (b < 0xF0) then i = i + 3
        else i = i + 4 end
        count = count + 1
    end
    return count
end

--- Remove the last UTF-8 codepoint from s.
---@param s table
local function dropLastChar(s)
    if (s == "") then return "" end
    local p = #s
    while (p > 1) do
        local b = s:byte(p)
        if (b >= 0x80 and b < 0xC0) then
            p = p - 1
        else
            break
        end
    end
    return s:sub(1, p - 1)
end

---@param opts table|nil {x,y,w,h,thickness,placeholder,maxLen,layer,onSubmit,fontSize}
---@return GUI.TextInput
function TextInput.New(opts)
    opts = opts or {}
    local self = setmetatable({}, TextInput)
    self.x = opts.x or 0
    self.y = opts.y or 0
    self.w = opts.w or 200
    self.h = opts.h or 32
    self.thickness = opts.thickness or 3
    self.placeholder = opts.placeholder or ""
    self.maxLen = opts.maxLen or 16
    self.fontSize = opts.fontSize or FONT_H
    self.layer = opts.layer or 1000
    self.text = ""
    self.focused = false
    self._blink = 0
    self._cursorVisible = true
    self.onSubmit = opts.onSubmit
    self._destroyed = false
    local boxLayer    = self.layer
    local textLayer   = self.layer + 1
    local cursorLayer = self.layer + 2

    self._label = Label.New(self.placeholder, {self.x + TEXT_PAD, self:_labelY()}, textLayer)
    self._label:SetAlign("left")
    if (self.fontSize ~= FONT_H) then
        self._label:SetFontSize(self.fontSize)
    end
    if (self.placeholder ~= "") then
        self._label:SetColor(PLACEHOLDER_COLOR[1], PLACEHOLDER_COLOR[2], PLACEHOLDER_COLOR[3])
    end
    self._boxEntry = Layers.add_external(function()
        if (not self._destroyed) then
            local borderColor = self.focused and FOCUS_COLOR or BORDER_COLOR
            primitives.drawWindow(self.x, self.y, self.w, self.h,
                self.thickness, borderColor, {0, 0, 0})
        end
    end, boxLayer)
    self._cursorEntry = Layers.add_external(function()
        if (not self._destroyed and self.focused and self._cursorVisible) then
            self:_drawCursor()
        end
    end, cursorLayer)
    return self
end

--- Vertical offset that centres the glyphs inside the box.
---@return number
function TextInput:_labelY()
    return self.y + (self.h - self.fontSize) / 2 + 2
end

--- Cursor x = box x + pad + total text width (last letter.x + last letter.width).
--- For empty text, that's just box x + pad.
function TextInput:_cursorX()
    local inst = self._label:Inst()
    local letters = inst and inst.letters
    if (not letters or #letters == 0) then
        return self.x + TEXT_PAD
    end
    local last = letters[#letters]
    return self.x + TEXT_PAD + (last.x + last.width)
end

function TextInput:_drawCursor()
    local cx = self:_cursorX()
    local cy = self.y + 5
    local ch = self.h - 10
    primitives.drawRect(cx + 1, cy, CURSOR_W, ch, {1, 1, 1})
end

function TextInput:_refresh()
    if (self.text == "") then
        self._label:SetText(self.placeholder)
        self._label:SetColor(PLACEHOLDER_COLOR[1], PLACEHOLDER_COLOR[2], PLACEHOLDER_COLOR[3])
    else
        self._label:SetText(self.text)
        self._label:SetColor(1, 1, 1)
    end
end

--- Hit-test the box rect (including the border).
---@param px number
---@param py number
function TextInput:ContainsPoint(px, py)
    return px >= self.x and px <= self.x + self.w
       and py >= self.y and py <= self.y + self.h
end

--- Focus the field (enables OS text input + key repeat for backspace hold).
function TextInput:Focus()
    if (self.focused) then return end
    self.focused = true
    self._blink = 0
    self._cursorVisible = true
    SE.keyboard.setTextInput(true)
    SE.keyboard.setKeyRepeat(true)
end

--- Blur the field (disables OS text input + key repeat).
function TextInput:Blur()
    if (not self.focused) then return end
    self.focused = false
    SE.keyboard.setTextInput(false)
    SE.keyboard.setKeyRepeat(false)
end

function TextInput:SetFocused(v)
    if (v) then self:Focus() else self:Blur() end
end

function TextInput:SetText(t)
    self.text = tostring(t or "")
    if (self.maxLen > 0 and charCount(self.text) > self.maxLen) then
        local i, count = 1, 0
        while (i <= #self.text and count < self.maxLen) do
            local b = self.text:byte(i)
            if (b < 0x80) then i = i + 1
            elseif (b < 0xC0) then i = i + 1
            elseif (b < 0xE0) then i = i + 2
            elseif (b < 0xF0) then i = i + 3
            else i = i + 4 end
            count = count + 1
        end
        self.text = self.text:sub(1, i - 1)
    end
    self:_refresh()
end

function TextInput:GetText()
    return self.text
end

--- love.textinput handler. Append the character(s); single-line so newlines
--- are stripped. Respects maxLen (character count, UTF-8 aware).
---@param text table
function TextInput:HandleTextInput(text)
    if (not self.focused) then return end
    if (not text or text == "") then return end
    text = text:gsub("[\r\n]", "")
    if (text == "") then return end
    local new = self.text .. text
    if (self.maxLen > 0 and charCount(new) > self.maxLen) then
        local i, count = 1, 0
        while (i <= #new and count < self.maxLen) do
            local b = new:byte(i)
            if (b < 0x80) then i = i + 1
            elseif (b < 0xC0) then i = i + 1
            elseif (b < 0xE0) then i = i + 2
            elseif (b < 0xF0) then i = i + 3
            else i = i + 4 end
            count = count + 1
        end
        new = new:sub(1, i - 1)
    end
    self.text = new
    self:_refresh()
end

--- love.keypressed handler. Returns true if the key was consumed.
---   backspace -> remove last UTF-8 codepoint
---   escape    -> blur
---   return/kpenter -> fire onSubmit
---@param key string
---@return boolean
function TextInput:HandleKeyPressed(key)
    if (not self.focused) then return false end
    if (key == "backspace") then
        if (#self.text > 0) then
            self.text = dropLastChar(self.text)
            self:_refresh()
        end
        return true
    elseif (key == "escape") then
        self:Blur()
        return true
    elseif (key == "return" or key == "kpenter") then
        if (self.onSubmit) then self.onSubmit(self) end
        return true
    end
    return false
end

--- Advance the cursor blink. Call from scene.update.
---@param dt number
function TextInput:Update(dt)
    if (not self.focused) then return end
    self._blink = self._blink + 1
    if (self._blink >= BLINK_PERIOD) then
        self._blink = 0
        self._cursorVisible = not self._cursorVisible
    end
end

function TextInput:SetPosition(x, y)
    self.x = x
    self.y = y
    self._label:SetPosition(x + TEXT_PAD, self:_labelY())
end

--- Change the glyph size (13 for compact tool UIs, 27 for full-size fields).
---@param size number
function TextInput:SetFontSize(size)
    if (type(size) ~= "number" or size <= 0) then return end
    self.fontSize = size
    self._label:SetFontSize(size)
    self._label:SetPosition(self.x + TEXT_PAD, self:_labelY())
end

function TextInput:Destroy()
    if (self._destroyed) then return end
    self._destroyed = true
    if (self.focused) then
        SE.keyboard.setTextInput(false)
        SE.keyboard.setKeyRepeat(false)
    end
    if (self._label) then
        self._label:Destroy()
        self._label = nil
    end
    if (self._cursorEntry) then
        Layers.remove_external(self._cursorEntry)
        self._cursorEntry = nil
    end
    if (self._boxEntry) then
        Layers.remove_external(self._boxEntry)
        self._boxEntry = nil
    end
end
TextInput.Remove = TextInput.Destroy

return TextInput
