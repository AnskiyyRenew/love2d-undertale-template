---@class BorderModule
local Border = {}

local presets = {
    idle  = "idle.png",
    ruins = "ruins.png",
    snowy = "snowy.png",
    waterfall = "waterfall.png",
    hotland = "hotland.png",
    newhome = "newhome.png",
    truelab = "truelab.png",
}

local BORDER_ROOT = "Resources/Sprites/Border/"
local GAME_BORDER_ROOT = "Game/Resources/Sprites/Border/"

local cache = {}

--- Test whether a file exists on the LÖVE filesystem. LÖVE 11 returns a table
--- from getInfo, LÖVE 12 returns the info directly, so only truthiness is
--- trusted; a one-byte read is the last resort.
---@param path string
---@return boolean
local function fileExists(path)
    if (not path) or (path == "") then return false end

    local ok, info = pcall(function()
        return SE.filesystem.getInfo and SE.filesystem.getInfo(path)
    end)
    if (ok and info) then return true end

    local readable, data = pcall(function()
        return love.filesystem.read(path, 1)
    end)
    return (readable and data ~= nil)
end

--- Resolve a border art path to the file that should actually be loaded.
--- Absolute and already-rooted paths are used as-is; a path relative to the
--- border folder resolves Game first, then the main Resources/Sprites/ copy.
---@param path string
---@return string|nil
local function resolveBorderPath(path)
    if (not path) or (path == "") then return nil end

    path = path:gsub("\\", "/")

    if (path:sub(1, 1) == "/") then return path end
    if (path:sub(1, #GAME_BORDER_ROOT) == GAME_BORDER_ROOT) then return path end

    if (path:sub(1, #BORDER_ROOT) == BORDER_ROOT) then
        local game_path = GAME_BORDER_ROOT .. path:sub(#BORDER_ROOT + 1)
        if (fileExists(game_path)) then return game_path end
        return path
    end

    local game_path = GAME_BORDER_ROOT .. path
    if (fileExists(game_path)) then return game_path end

    return BORDER_ROOT .. path
end

local currentKey = nil
local currentImg = nil
local target    = 0
local speed     = 0
Border.enabled = true
Border.alpha   = 0

---@param name string
---@param path string Path relative to Resources/Sprites/Border/; a
---                    Game/Resources/Sprites/Border/ copy wins when it exists.
function Border.RegisterImage(name, path)
    if (name and path) then
        presets[name] = path
    end
end

---@param img string A registered name, or a path relative to
---                  Resources/Sprites/Border/ (Game copy wins when it exists).
function Border.SetImage(img)
    if (not img or img == "") then return end
    if (img == currentKey and currentImg) then return end

    local path = resolveBorderPath(presets[img] or img)
    if (not path) then return end

    local image = cache[path]
    if (not image) then
        image = SE.graphics.newImage(path)
        image:setFilter("linear", "linear")
        cache[path] = image
    end

    currentKey = img
    currentImg = image
end

---@param on boolean
function Border.SetEnabled(on)
    Border.enabled = (on ~= false)
end

---@param a number
function Border.SetAlpha(a)
    Border.alpha = math.max(0, math.min(1, a or 0))
    target = Border.alpha
    speed = 0
end

---@param dur number|nil
function Border.FadeIn(dur)
    dur = (dur and dur > 0) and dur or 1
    target = 1
    speed = 1 / dur
end

---@param dur number|nil
function Border.FadeOut(dur)
    dur = (dur and dur > 0) and dur or 1
    target = 0
    speed = 1 / dur
end

---@param dt number
function Border.Update(dt)
    if (speed == 0) then return end

    if (Border.alpha < target) then
        Border.alpha = math.min(target, Border.alpha + speed * dt)
    elseif (Border.alpha > target) then
        Border.alpha = math.max(target, Border.alpha - speed * dt)
    end

    if (Border.alpha == target) then
        speed = 0
        if (target == 0) then
            Border.enabled = false
        end
    end
end

local opening_x, opening_y = nil, nil
--- Manually align the frame's opening (in art pixels, from the art's top-left).
---@param x number
---@param y number
function Border.SetOpening(x, y)
    opening_x, opening_y = x, y
end

--- Offset of the opening inside the frame art (auto = canvas centred in the art).
---@param imgW number|nil Image width (defaults to the current frame art).
---@param imgH number|nil Image height.
---@return number ox, number oy
function Border.GetOpening(imgW, imgH)
    if (opening_x and opening_y) then
        return opening_x, opening_y
    end
    if ((not imgW or not imgH) and currentImg) then
        imgW, imgH = currentImg:getDimensions()
    end
    imgW = imgW or CANVAS_WIDTH
    imgH = imgH or CANVAS_HEIGHT
    return math.max(0, (imgW - CANVAS_WIDTH) * 0.5),
           math.max(0, (imgH - CANVAS_HEIGHT) * 0.5)
end

function Border.Draw()
    if (not Border.enabled or Border.alpha <= 0) then return end

    if (not currentImg) then
        Border.SetImage("ruins")
    end
    if (not currentImg) then return end

    local imgW, imgH = currentImg:getDimensions()
    local ox, oy = Border.GetOpening(imgW, imgH)
    local s = ScreenScale or 1
    local x = (DrawX or 0) - ox * s
    local y = (DrawY or 0) - oy * s

    SE.graphics.push()
    SE.graphics.origin()
    SE.graphics.setColor(1, 1, 1, Border.alpha)
    SE.graphics.draw(currentImg, x, y, 0, s, s)
    SE.graphics.pop()
end

return Border
