--- Bullets.lua - generic rectangular bullets, used by waves exported from BoneEditor
--- Follows the 2D bone convention of Attacks.Bones: the local y axis runs along the
--- bullet's length, so rotation = 0 points up and 90 points right; velocity is in
--- px per frame, angles in degrees.
---
--- Usage:
---   local bullets = wave.Import("Attacks.Bullets")
---   local b = bullets.New(320, 200, 90, 30, 10)
---   b.vx, b.vy, b.vr = 2, 0, 5          -- constant drift / spin (optional)
---   b.HurtMode = "blue"                  -- normal/blue/orange/green/yellow (optional)
---   b.Step = function(s) ... end         -- per-frame custom logic (optional)
---   bullets.Update(dt)                   -- call from wave.Update
---
--- Easing works with Tween directly: Tween.CreateTween(function(v) b.x = v end, ...)
--- The tween overwrites the position every frame while it runs, then vx/vy take over
--- again - same semantics as the editor preview.

local bullets = {
    _list = {}
}

--- Creates a rectangular bullet.
---@param x number          spawn X
---@param y number
---@param angle number|nil  initial angle in degrees (0 = up)
---@param length number|nil length along the facing direction (px)
---@param width number|nil  width across (px)
---@param color table|nil   tint (defaults to the global MainColor)
---@return table
function bullets.New(x, y, angle, length, width, color)
    local bullet = {
        x = (x or 320),
        y = (y or 240),
        rotation = (angle or 0),
        vx = 0,
        vy = 0,
        vr = 0,
        length = (length or 20),
        width = (width or 10),
        HurtMode = "normal",
        isBullet = true,
        layer = "Bullets",
        Step = nil
    }

    local spr = Sprites.CreateSprite("px.png", bullet.layer)
    spr.color = (color or Global.GetVariable("MainColor"))
    spr.isBullet = true
    spr.pixel_snap = false
    spr:Scale(bullet.width, bullet.length)
    spr:MoveTo(bullet.x, bullet.y)
    spr.rotation = bullet.rotation
    bullet._spr = spr

--- Destroys the bullet and its sprite. Idempotent.
    function bullet:Destroy()
        if (self._destroyed) then
            return
        end
        self._destroyed = true
        self._spr:Destroy()
        for i = #bullets._list, 1, -1
        do
            if (bullets._list[i] == self) then
                table.remove(bullets._list, i)
            end
        end
    end

--- Resizes the bullet (length runs along its facing axis).
    function bullet:SetShape(length, width)
        self.length = (length or self.length)
        self.width = (width or self.width)
        if (self.spritePath) then
            -- Sprite bullet: scale uniformly by length, keeping the source aspect ratio
            local ih = math.max(1, self._spr.height or 1)
            self.scale = (self.length / ih) * (self._scaleFactor or 1)
            self._spr:Scale(self.scale, self.scale)
        else
            self._spr:Scale(self.width, self.length)
        end
    end

--- Changes the hurt mode, e.g. "normal", "blue", "orange", "green", "yellow".
    function bullet:SetMode(mode)
        self.HurtMode = (mode or "normal")
    end

--- Per-frame update: velocity accumulation, custom Step, then sprite sync.
    function bullet:Update(dt)
        self.x = self.x + self.vx
        self.y = self.y + self.vy
        self.rotation = self.rotation + self.vr
        if (self.Step) then
            self:Step(dt)
        end
        self._spr:MoveTo(self.x, self.y)
        self._spr.rotation = self.rotation
        self._spr.HurtMode = self.HurtMode
    end

--- Clips the bullet to one or more masks (e.g. the battle arena).
---@param mask table|nil a single mask or a list of masks; nil clears it
    function bullet:SetMask(mask)
        if (self._spr and self._spr.SetStencils) then
            self._spr:SetStencils(mask)
        end
        self.masked = mask
    end

--- Sets tint / opacity without touching the sprite path.
    function bullet:SetTint(color, alpha)
        if (color) then
            self._spr.color = color
            if (self._spr.color[4] ~= nil and alpha ~= nil) then self._spr.color[4] = alpha end
        end
        if (alpha) then self._spr.alpha = alpha end
    end

    table.insert(bullets._list, bullet)
    return bullet
end

--- Creates a bullet with a custom sprite (path is relative to Resources/Sprites).
---@param path string        sprite path, e.g. "Attacks/Sans/spr_s_bonebul_top_0.png"
---@param x number
---@param y number
---@param angle number|nil  initial angle in degrees
---@param length number|nil displayed length along the facing axis (scaled from the source image)
---@param opts table|nil    { layer=, scale=, alpha=, color= }
---@return table
function bullets.NewSprite(path, x, y, angle, length, opts)
    opts = opts or {}
    local bullet = bullets.New(x, y, angle, length, 10, opts.color)
    bullet._spr:Destroy()

    local layer = opts.layer or bullet.layer
    local spr = Sprites.CreateSprite(path, layer)
    spr.color = (opts.color or Global.GetVariable("MainColor"))
    spr.isBullet = true
    spr.pixel_snap = false
    if (opts.alpha) then spr.alpha = opts.alpha end

    local ih = math.max(1, spr.height or 1)
    local factor = opts.scale or 1
    local scale = ((type(length) == "number" and length > 0) and (length / ih) or 1) * factor
    spr:Scale(scale, scale)
    spr:MoveTo(bullet.x, bullet.y)
    spr.rotation = bullet.rotation

    bullet._spr = spr
    bullet.layer = layer
    bullet.spritePath = path
    bullet._scaleFactor = factor
    bullet.scale = scale
    return bullet
end

--- Drives every bullet once per frame; call inside wave.Update.
---@param dt number
function bullets.Update(dt)    for i = #bullets._list, 1, -1
    do
        local b = bullets._list[i]
        if (b) then
            b:Update(dt)
        end
    end
end

--- Destroys all bullets.
function bullets.Clear()
    for i = #bullets._list, 1, -1
    do
        bullets._list[i]:Destroy()
    end
end

return bullets
