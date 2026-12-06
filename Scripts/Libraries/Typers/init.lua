--- State and methods shared by every typer instance returned by the sub modules.
--- The methods are attached per instance inside each `New`, so they are declared
--- here instead of being inferred from the constructor body.
---@class Typers.Text
---@field text string
---@field x number
---@field y number
---@field layer number
---@field size number[] Auto-wrap box as {width, height}; {640, 0} disables wrapping.
---@field align string
---@field alpha number
---@field color number[]
---@field scale number
---@field effect table
---@field auto_wrap boolean
---@field letters table[]|nil Letter list; nil after Destroy.
---@field lines table[]|nil
---@field outline any
---@field UseBondFont fun(self: Typers.Text, config: table|nil)
---@field GetWidth fun(self: Typers.Text): number
---@field GetHeight fun(self: Typers.Text): number
---@field GetLettersSize fun(self: Typers.Text): number, number
---@field Destroy fun(self: Typers.Text)
---@field Remove fun(self: Typers.Text)

--- Plain text block without a bubble or portrait.
---@class Typers.InstText: Typers.Text
---@field SetAlign fun(self: Typers.InstText, mode: string|nil)
---@field SetText fun(self: Typers.InstText, new_text: string)
---@field SetColor fun(self: Typers.InstText, r: number, g: number, b: number)
---@field Rebuild fun(self: Typers.InstText)

--- Text typer drawn inside a speech bubble.
---@class Typers.NText: Typers.Text
---@field ShowBubble fun(self: Typers.NText, dir: string|nil, pos: number[]|nil)
---@field HideBubble fun(self: Typers.NText)
---@field Reset fun(self: Typers.NText, pattern: string|nil)
---@field MoveTo fun(self: Typers.NText, x: number, y: number)
---@field SetText fun(self: Typers.NText, texts: string|string[])
---@field SetupPortrait fun(self: Typers.NText)
---@field RemovePortrait fun(self: Typers.NText)
---@field Update fun(self: Typers.NText, dt: number)
---@field Draw fun(self: Typers.NText)

--- Text typer with inline effect tags such as [shake] or [color].
---@class Typers.EText: Typers.NText
---@field SetFontSize fun(self: Typers.EText, size: number)
---@field SetFunc fun(self: Typers.EText, name: string, fn: function)

--- Text typer fed by a builder callback instead of a plain string.
---@class Typers.SText: Typers.Text
---@field ShowBubble fun(self: Typers.SText, dir: string|nil, pos: number[]|nil)
---@field HideBubble fun(self: Typers.SText)
---@field Reset fun(self: Typers.SText, pattern: string|nil)
---@field MoveTo fun(self: Typers.SText, x: number, y: number)
---@field SetupPortrait fun(self: Typers.SText)
---@field RemovePortrait fun(self: Typers.SText)
---@field Update fun(self: Typers.SText, dt: number)
---@field Draw fun(self: Typers.SText)

---@class TypersModule
---@field NText Typers.NTextModule
---@field EText Typers.ETextModule
---@field SText Typers.STextModule
---@field InstText Typers.InstTextModule
---@field _cc table[]
local Typers = {
    _cc = {}
}

local path = (...):match("(.-)[^%.]+$")
Typers.NText = require(path .. "Typers.ntext")
Typers.EText = require(path .. "Typers.etext")
Typers.SText = require(path .. "Typers.stext")
Typers.InstText = require(path .. "Typers.insttext")

local CC_DEFAULT_LIFE = 125

--- Destroy a CC's InstText and drop it from the update list. Safe from inside a
--- CC's own anim_func: Typers.Update walks the list backwards.
---@param cc table
local function cc_dispose(cc)
    if (not cc) then return end
    cc._dead = true
    if (cc.inst and cc.inst.Destroy) then
        cc.inst:Destroy()
    end
    for i = #Typers._cc, 1, -1 do
        if (Typers._cc[i] == cc) then
            table.remove(Typers._cc, i)
        end
    end
end

--- Remove one floating text created by CCAdd, destroying its InstText instance.
--- Custom anim_func CCs never end on their own, so call this when done.
function Typers.CCRemove(cc)
    cc_dispose(cc)
end

local function cc_default_anim(self)
    self.time = self.time + 1
    if (self.time == 1) then
        Tween.CreateTween(function (v)
            self.inst.alpha = v
        end, "Linear", "", 0, 1, 40)
        Tween.CreateTween(function (v)
            self.inst.alpha = v
        end, "Linear", "", 1, 0, 40, 70)
        Tween.CreateTween(function (v)
            self.inst.y = v
        end, "Quad", "Out", self.inst.y, self.inst.y - 30, 50)
        Tween.CreateTween(function (v)
            self.inst.y = v
        end, "Quad", "In", self.inst.y - 30, self.inst.y - 60, 50, 70)
    elseif (self.time >= CC_DEFAULT_LIFE) then
        cc_dispose(self)
    end
end

function Typers.CCAdd(text, x, y, layer, align, anim_func)
    local cc = {
        time = 0,
        inst = Typers.InstText.New(text, {x, y}, (layer or 0)),
        func = anim_func or cc_default_anim
    }
    cc.inst.alpha = 0
    cc.inst:SetAlign((align or "center"))

    table.insert(Typers._cc, cc)
    return cc
end

--- Width and height of the text a typer currently holds, as two numbers.
--- Works on any typer instance; `0, 0` when it holds no letters.
---@param typer table
function Typers.GetLettersSize(typer)
    if (typer and typer.GetLettersSize) then
        return typer:GetLettersSize()
    end
    return 0, 0
end

function Typers.Update(dt)
    Typers.NText.Update(dt)
    Typers.EText.Update(dt)
    Typers.SText.Update(dt)

    for i = #Typers._cc, 1, -1
    do
        local c = Typers._cc[i]
        if (c and not c._dead) then
            c:func()
        else
            table.remove(Typers._cc, i)
        end
    end
end

--- Destroy all active typer instances across all modules.
function Typers.ClearAll()
    local modules = {Typers.NText, Typers.EText, Typers.SText, Typers.InstText}
    for _, mod in ipairs(modules) do
        if (mod and mod.insts) then
            for i = #mod.insts, 1, -1 do
                local typer = mod.insts[i]
                if (typer and typer.Destroy) then
                    typer:Destroy()
                end
            end
            mod.insts = {}
        end
    end

    for i = #Typers._cc, 1, -1 do
        local cc = Typers._cc[i]
        if (cc and cc.inst and cc.inst.Destroy) then
            cc.inst:Destroy()
        end
        table.remove(Typers._cc, i)
    end
end

return Typers
