---@class MasksModule
local masks = {}

---Generate a new mask.
---@param shape string  "rect"/"rectangle", "ellipse"/"circle", or "image"/"img"
---@param x number
---@param y number
---@param w number  rect/ellipse: bbox width; image: target width (0 = native image width)
---@param h number  rect/ellipse: bbox height; image: target height (0 = native image height)
---@param r number  Rotation in degrees
---@param value number  Stencil layer value
---@param image love.Image|table|nil  love.Image or sprite table (with .image) for "image" shape.
---@return table
function masks.New(shape, x, y, w, h, r, value, image)
    local self = {
        shape = shape or "rect",
        x = x or 0,
        y = y or 0,
        w = w or 0,
        h = h or 0,
        r = r or 0,
        value = value or 1,
        isactive = true,
        image = image,
        scaleX = nil,
        scaleY = nil,
        ox = nil,
        oy = nil,
    }

---Let a mask follow a sprite's position, scale, and rotation.
---Image masks derive w/h from the scaled size; manual scaleX/scaleY still win.
---@param sprite table
    function self:Follow(sprite)
        self.x = sprite.x
        self.y = sprite.y
        self.w = sprite.width * sprite.xscale
        self.h = sprite.height * sprite.yscale
        self.r = sprite.rotation
    end

    return self
end

-- LÖVE 11.5 only has stencil() + setStencilTest(), not the 12.x setStencilState().
-- The template game runs on 11.5, so branch on runtime capability and support both.
local has_stencil_state = (SE.graphics.setStencilState ~= nil)

---LÖVE 11: a single stencil() call draws every mask into the stencil buffer (cleared first by default).
---masks.Use then enables the test, and masks.Clear resets and disables it.
local function draw_masks_love11(tab)
    SE.graphics.stencil(function()
        for _, mask in ipairs(tab) do
            if mask.isactive ~= false then
                SE.graphics.push()
                SE.graphics.translate(mask.x, mask.y)
                SE.graphics.rotate(math.rad(mask.r))

                if mask.shape == "rect" or mask.shape == "rectangle" then
                    SE.graphics.rectangle("fill", -mask.w / 2, -mask.h / 2, mask.w, mask.h)
                elseif mask.shape == "ellipse" or mask.shape == "circle" then
                    SE.graphics.ellipse("fill", 0, 0, mask.w / 2, mask.h / 2)
                elseif mask.shape == "image" or mask.shape == "img" then
                    local img = mask.image
                    if img and type(img) == "table" and img.image then
                        img = img.image
                    end
                    if img then
                        local iw, ih = img:getDimensions()
                        local sx = mask.scaleX or (mask.w and mask.w > 0 and mask.w / iw or 1)
                        local sy = mask.scaleY or (mask.h and mask.h > 0 and mask.h / ih or 1)
                        SE.graphics.draw(img, 0, 0, 0, sx, sy,
                            mask.ox or (iw / 2), mask.oy or (ih / 2))
                    end
                end

                SE.graphics.pop()
            end
        end
    end, "replace", 1)
end

---Write masks into the stencil buffer (call this before drawing masked content).
---Uses LÖVE 12's setStencilState API, falls back to stencil()/setStencilTest on 11.
---@param tab table  Array of mask objects
function masks.Draw(tab)
    if not tab or #tab == 0 then return end

    if not has_stencil_state then
        local ok, err = pcall(draw_masks_love11, tab)
        if not ok then
            print("[WARNING] Masks.Draw - stencil masking unavailable: " .. tostring(err))
        end
        return
    end

    SE.graphics.push()
    local ok, err = pcall(function()
        SE.graphics.setColorMask(false)
        SE.graphics.setStencilState("increment", "always", 1)

        for _, mask in ipairs(tab) do
            if mask.isactive ~= false then
                SE.graphics.push()
                SE.graphics.translate(mask.x, mask.y)
                SE.graphics.rotate(math.rad(mask.r))

                if mask.shape == "rect" or mask.shape == "rectangle" then
                    SE.graphics.rectangle("fill", -mask.w / 2, -mask.h / 2, mask.w, mask.h)
                elseif mask.shape == "ellipse" or mask.shape == "circle" then
                    SE.graphics.ellipse("fill", 0, 0, mask.w / 2, mask.h / 2)
                elseif mask.shape == "image" or mask.shape == "img" then
                    local img = mask.image
                    if img and type(img) == "table" and img.image then
                        img = img.image
                    end

                    if img then
                        local iw, ih = img:getDimensions()
                        local sx = mask.scaleX or (mask.w and mask.w > 0 and mask.w / iw or 1)
                        local sy = mask.scaleY or (mask.h and mask.h > 0 and mask.h / ih or 1)
                        local ox = mask.ox or (iw / 2)
                        local oy = mask.oy or (ih / 2)

                        SE.graphics.draw(img, 0, 0, 0, sx, sy, ox, oy)
                    end
                end

                SE.graphics.pop()
            end
        end
    end)

    SE.graphics.setColorMask(true)
    SE.graphics.setStencilState()
    SE.graphics.pop()

    if not ok then
        print("[WARNING] Masks.Draw - stencil masking unavailable: " .. tostring(err))
    end
end

---Activate stencil test so subsequent drawing is clipped to mask areas.
function masks.Use(value)
    if not has_stencil_state then
        local ok = pcall(SE.graphics.setStencilTest, "greater", value or 0)
        if not ok then
            print("[WARNING] Masks.Use - stencil masking unavailable")
        end
        return
    end

    local ok, err = pcall(function()
        SE.graphics.setStencilState("keep", "greater", value or 0)
    end)

    if not ok then
        print("[WARNING] Masks.Use - stencil masking unavailable: " .. tostring(err))
    end
end

---Disable stencil test and zero the stencil buffer.
---setStencilState() with no args only switches the test OFF: values already in
---the buffer stay there, and Draw/Use would then leak a mask across frames.
---So the buffer is zeroed first ("replace"/0 + a full-canvas rect, colour masked
---off), and only then the test is disabled.
---push("all")/pop() restores the caller's stencil state ("keep, greater", test
---ON), so the test must be disabled again after pop() or every later draw is
---rejected and the canvas goes black.
function masks.Clear()
    if not has_stencil_state then
        -- LÖVE 11: disable the test first, then wipe the buffer with stencil("replace", 0)
        -- (stencil defaults to keepvalues=false, so it clears the whole buffer)
        local ok = pcall(function()
            SE.graphics.setStencilTest()
            SE.graphics.stencil(function() end, "replace", 0)
        end)
        if not ok then
            print("[WARNING] Masks.Clear - stencil masking unavailable")
        end
        return
    end

    local ok, err = pcall(function()
        SE.graphics.push("all")
        SE.graphics.origin()
        SE.graphics.setColorMask(false)
        SE.graphics.setStencilState("replace", "always", 0)
        local w, h = SE.graphics.getDimensions()
        if (w and h and w > 0 and h > 0) then
            SE.graphics.rectangle("fill", 0, 0, w, h)
        end
        SE.graphics.setColorMask(true)
        SE.graphics.setStencilState()
        SE.graphics.pop()
        SE.graphics.setStencilState()
    end)

    if not ok then
        print("[WARNING] Masks.Clear - stencil masking unavailable: " .. tostring(err))
    end
end

return masks
