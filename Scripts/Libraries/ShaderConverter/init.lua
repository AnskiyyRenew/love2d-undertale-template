--- Converts ShaderToy and FragCoord GLSL into LÖVE shaders and drives them.

local _p = (...):match("(.-)[^%.]+$")
local path = _p .. "ShaderConverter."

local convert = require(path .. "convert")
local rules = require(path .. "rules")

---@class ShaderConverterAudio
---@field source table
---@field data table
---@field imageData table
---@field image table?
---@field id number|string

---@class ShaderConverterShader
---@field original string
---@field common string|nil
---@field code string
---@field externs string
---@field source string "shadertoy" or "fragcoord"
---@field runtimeFlags table
---@field uniforms string[]
---@field slots table
---@field textures table
---@field hostChannels table
---@field tuners table[]
---@field audio ShaderConverterAudio?
---@field time number
---@field frame integer
---@field scroll number
---@field shader love.Shader

---@class ShaderConverterPass
---@field name string
---@field shaderObj ShaderConverterShader
---@field canvasA table
---@field canvasB table
---@field ping boolean

---@class ShaderConverterProject
---@field passes ShaderConverterPass[]
---@field time number
---@field frame integer

---@class ShaderConverterModule
local ShaderConverter = {}

local Shader = {}
Shader.__index = Shader

local Project = {}
Project.__index = Project

---@return number, number
local function canvasSize()
    return CANVAS_WIDTH or SE.graphics.getWidth(), CANVAS_HEIGHT or SE.graphics.getHeight()
end

--- Mouse position in canvas pixels, top-left origin, independent of the game scale.
---@return number, number
local function canvasMouse()
    local scale = ScreenScale or 1
    if scale == 0 then
        scale = 1
    end
    local mx, my = SE.mouse.getPosition()
    return (mx - (DrawX or 0)) / scale, (my - (DrawY or 0)) / scale
end

--- Whether the compiled shader really exposes that name. LÖVE drops a uniform
--- the GLSL compiler optimized away, and sending to it throws.
---@param target love.Shader
---@param name string
---@return boolean
local function hasUniform(target, name)
    if not target then
        return false
    end
    if type(target.hasUniform) ~= "function" then
        return true
    end
    return target:hasUniform(name)
end

--- Send only when the compiled shader still has that uniform.
---@param target love.Shader
---@param name string
---@param value any
local function trySend(target, name, value)
    if hasUniform(target, name) then
        target:send(name, value)
    end
end

---@param size? integer
---@return love.Image
local function newNoiseTexture(size)
    size = size or rules.DEFAULT_NOISE_SIZE
    local imageData = SE.image.newImageData(size, size)

    for x = 0, size - 1 do
        for y = 0, size - 1 do
            imageData:setPixel(x, y, SE.math.random(), SE.math.random(), SE.math.random(), 1)
        end
    end

    local img = SE.graphics.newImage(imageData)
    img:setWrap("repeat", "repeat")
    img:setFilter("nearest", "nearest")
    return img
end

local binders = {}

local updateAudio

---@param s ShaderConverterShader
---@param dt number
binders.iTime = function(s, dt)
    s._time = (s._time or 0) + dt
    s.shader:send("iTime", s._time)
end

---@param s ShaderConverterShader
---@param dt number
binders.u_time = function(s, dt)
    s._time = (s._time or 0) + dt
    s.shader:send("u_time", s._time)
end

---@param s ShaderConverterShader
---@param dt number
binders.iTimeDelta = function(s, dt)
    s.shader:send("iTimeDelta", dt)
end

---@param s ShaderConverterShader
---@param dt number
binders.u_time_delta = function(s, dt)
    s.shader:send("u_time_delta", dt)
end

---@param s ShaderConverterShader
binders.iFrame = function(s)
    s._frame = (s._frame or 0) + 1
    s.shader:send("iFrame", s._frame)
end

---@param s ShaderConverterShader
binders.u_frame = function(s)
    s._frame = (s._frame or 0) + 1
    s.shader:send("u_frame", s._frame)
end

---@param s ShaderConverterShader
binders.iResolution = function(s)
    local w, h = canvasSize()
    s.shader:send("iResolution", { w, h, 1 })
end

---@param s ShaderConverterShader
binders.u_resolution = function(s)
    local w, h = canvasSize()
    s.shader:send("u_resolution", { w, h })
end

---@param s ShaderConverterShader
binders.iMouse = function(s)
    local mx, my = Keyboard.GetMousePosition()
    s.shader:send("iMouse", { mx, my, 0, 0 })
end

---@param s ShaderConverterShader
binders.u_mouse = function(s)
    local mx, my = canvasMouse()
    local _, h = canvasSize()
    local py = h - my
    local down = SE.mouse.isDown(1)
    s.shader:send("u_mouse", { mx, py, down and mx or -1, down and py or -1 })
end

---@param s ShaderConverterShader
binders.u_drag = function(s)
    s.shader:send("u_drag", { s._dragX or 0, s._dragY or 0 })
end

---@param s ShaderConverterShader
binders.u_scroll = function(s)
    s.shader:send("u_scroll", s.scroll or 0)
end

---@param s ShaderConverterShader
binders.u_date = function(s)
    local stamp = os.time()
    if s._dateStamp ~= stamp then
        s._dateStamp = stamp
        local t = os.date("*t", stamp)
        s._date = { t.year, t.month, t.day, t.hour * 3600 + t.min * 60 + t.sec }
    end
    s.shader:send("u_date", s._date)
end

---@param s ShaderConverterShader
---@param dt number
binders.u_refresh_rate = function(s, dt)
    if dt > 0 then
        s._fps = (s._fps or 60) * 0.9 + (1 / dt) * 0.1
    end
    s.shader:send("u_refresh_rate", math.floor((s._fps or 60) + 0.5))
end

---@param s ShaderConverterShader
binders.iChannelResolution = function(s)
    for i = 0, rules.CHANNEL_COUNT - 1 do
        local tex = s.textures[i]
        if tex and not s.hostChannels[i] then
            local w, h = tex:getDimensions()
            s.shader:send("iChannelResolution" .. i, { w, h, 0 })
        end
    end
end

--- Create a Shader wrapper from host GLSL.
---@param code string Source code from ShaderToy or fragcoord.xyz.
---@param options table|number|string|nil
---  - `source`: "auto" (default), "shadertoy" or "fragcoord"
---  - `common`: code prepended verbatim, the Common tab of a fragcoord.xyz project
---  - `hostChannel` / `hostChannels`: channel id (ShaderToy) or sampler name (FragCoord)
---  - `hostFlipY`: false to disable the y flip on host-channel sampling
---@return ShaderConverterShader
function ShaderConverter.convert(code, options)
    local converted = convert.convert(code, rules, options)

    local shader = {
        original = code,
        common = converted.common,
        code = converted.code,
        externs = converted.externs,
        source = converted.source,
        runtimeFlags = converted.runtimeFlags,
        uniforms = converted.uniforms,
        slots = converted.slots,
        hostChannels = converted.hostChannels or {},
        tuners = converted.tuners or {},
        textures = {},
        time = 0,
        frame = 0,
        scroll = 0,
        shader = nil,
    }

    setmetatable(shader, Shader)

    for key in pairs(shader.slots) do
        if not shader.hostChannels[key] then
            shader.textures[key] = newNoiseTexture(rules.DEFAULT_NOISE_SIZE)
        end
    end

    shader.shader = SE.graphics.newShader(shader.code)

    --- A declaration that no pass body actually reads is dropped by the GLSL
    --- compiler, and sending to a missing uniform throws. Keep only live ones,
    --- which is common when a shared Common tab declares more than one pass uses.
    if type(shader.shader.hasUniform) == "function" then
        for i = #shader.uniforms, 1, -1 do
            local name = shader.uniforms[i]
            if not shader.shader:hasUniform(name) then
                table.remove(shader.uniforms, i)
                shader.runtimeFlags[name] = nil
            end
        end
        for key in pairs(shader.textures) do
            local name = convert.slotName(key)
            if not shader.shader:hasUniform(name) then
                shader.textures[key] = nil
                shader.runtimeFlags[name] = nil
            end
        end
        for i = #shader.tuners, 1, -1 do
            if not shader.shader:hasUniform(shader.tuners[i].name) then
                table.remove(shader.tuners, i)
            end
        end
    end

    for _, tuner in ipairs(shader.tuners) do
        local value = tuner.values
        if tuner.integer then
            for i = 1, #value do
                value[i] = math.floor(value[i])
            end
        end
        shader.shader:send(tuner.name, #value == 1 and value[1] or value)
    end

    return shader
end

--- Report which host the converter would pick for a piece of GLSL.
---@param code string
---@return string source "shadertoy" or "fragcoord"
function ShaderConverter.detectSource(code)
    return convert.detectSource(code, rules)
end

--- Generate a random noise image, the placeholder for every unused texture slot.
---@param size? integer
---@return love.Image
function ShaderConverter.newNoiseTexture(size)
    return newNoiseTexture(size)
end

---@param self ShaderConverterShader
---@param size? integer
---@return love.Image
function Shader:generateNoiseTexture(size)
    return newNoiseTexture(size)
end

--- Push uniforms and texture slots. Call once per frame.
---@param self ShaderConverterShader
---@param dt number Delta time in seconds.
function Shader:update(dt)
    if not self.shader then
        return
    end

    self.time = self.time + dt
    self.frame = self.frame + 1

    local mx, my = canvasMouse()
    local px, py = self._mouseX, self._mouseY
    if px and SE.mouse.isDown(1) then
        self._dragX = (self._dragX or 0) + (mx - px)
        self._dragY = (self._dragY or 0) + (py - my)
    end
    self._mouseX, self._mouseY = mx, my

    for _, token in ipairs(self.uniforms) do
        local bind = binders[token]
        if bind then
            bind(self, dt)
        end
    end

    updateAudio(self)

    for key, tex in pairs(self.textures) do
        if not self.hostChannels[key] then
            trySend(self.shader, convert.slotName(key), tex)
        end
    end
end

--- Bind an audio file to a texture slot, updated every frame.
---@param self ShaderConverterShader
---@param key number|string Channel id (ShaderToy) or sampler name (FragCoord).
---@param filepath string Path to the audio file.
function Shader:setAudioChannel(key, filepath)
    if self.hostChannels[key] then
        print("[ShaderConverter] channel " .. tostring(key) ..
              " is bound to the host texture; call ignored")
        return
    end
    if not hasUniform(self.shader, convert.slotName(key)) then
        print("[ShaderConverter] sampler " .. tostring(key) ..
              " is not used by this shader; call ignored")
        return
    end

    local source = SE.audio.newSource(filepath, "stream")
    source:setLooping(true)
    source:play()

    local soundData = SE.sound.newSoundData(filepath)
    self.audio = {
        source = source,
        data = soundData,
        imageData = SE.image.newImageData(rules.AUDIO_IMAGE_WIDTH, rules.AUDIO_IMAGE_HEIGHT),
        id = key,
    }

    self.audio.image = SE.graphics.newImage(self.audio.imageData)
    self.textures[key] = self.audio.image
end

--- Assign a texture to a slot.
---@param self ShaderConverterShader
---@param key number|string Channel id (ShaderToy) or sampler name (FragCoord).
---@param texture table The texture to bind.
function Shader:setChannel(key, texture)
    if self.hostChannels[key] then
        print("[ShaderConverter] channel " .. tostring(key) ..
              " is bound to the host texture; call ignored")
        return
    end
    if not hasUniform(self.shader, convert.slotName(key)) then
        print("[ShaderConverter] sampler " .. tostring(key) ..
              " is not used by this shader; call ignored")
        return
    end

    self.textures[key] = texture
end

Shader.setTexture = Shader.setChannel

--- Send a custom uniform declared by the shader author.
---@param self ShaderConverterShader
---@param name string Uniform name.
---@param value any Value accepted by love.graphics.Shader:send.
function Shader:setUniform(name, value)
    if not hasUniform(self.shader, name) then
        print("[ShaderConverter] uniform " .. tostring(name) ..
              " is not used by this shader; call ignored")
        return
    end

    self.shader:send(name, value)
end

--- Activate the shader for the current draw operations.
---@param self ShaderConverterShader
function Shader:apply()
    SE.graphics.setShader(self.shader)
end

Shader.use = Shader.apply

--- Deactivate the shader.
---@param self ShaderConverterShader
function Shader:clear()
    SE.graphics.setShader()
end

--- Release the GPU shader resource.
---@param self ShaderConverterShader
function Shader:unload()
    if self.shader then
        self.shader:release()
        self.shader = nil
    end
end

--- Print and/or save the converted code.
---@param self ShaderConverterShader
---@param mode? string "final" (default), "original" or "extern".
---@param savePath? string If provided, writes the code to this path.
---@return string? The selected code string.
function Shader:printCode(mode, savePath)
    local target

    if mode == "original" then
        target = self.common and (self.common .. "\n" .. self.original) or self.original
    elseif mode == "extern" then
        target = self.externs
    else
        target = self.code
    end

    if type(target) ~= "string" then
        print("[ShaderConverter] No code available.")
        return
    end

    local lines = {}
    for line in target:gmatch("[^\r\n]+") do
        lines[#lines + 1] = line
    end

    local total = #lines
    local digits = tostring(total):len()
    local label = self.source == "fragcoord" and "FragCoord" or "ShaderToy"

    print("==================================================")
    print(" " .. label .. " Converted Code (" .. (mode or "final") .. ")")
    print(" Total Lines: " .. total)
    print("==================================================")

    for i, line in ipairs(lines) do
        local num = tostring(i)
        print(string.rep(" ", digits - #num) .. num .. " | " .. line)
    end

    print("==================================================")

    if savePath then
        SE.filesystem.write(savePath, target)
        print("[ShaderConverter] Code saved to: " .. savePath)
    end

    return target
end

--- FFT magnitude of a short sample block.
---@param samples number[]
---@return number[]
local function simpleFFT(samples)
    local N = #samples
    local result = {}

    for k = 1, N do
        local re, im = 0, 0
        for n = 1, N do
            local angle = 2 * math.pi * (k - 1) * (n - 1) / N
            re = re + samples[n] * math.cos(angle)
            im = im - samples[n] * math.sin(angle)
        end
        result[k] = math.sqrt(re * re + im * im)
    end

    return result
end

--- Refresh the waveform / spectrum texture bound by setAudioChannel.
---@param self ShaderConverterShader
function updateAudio(self)
    local audio = self.audio
    if not audio then
        return
    end

    local pos = audio.source:tell()
    local rate = audio.data:getSampleRate()
    local startSample = math.floor(pos * rate)
    local samples = {}

    for i = 0, rules.AUDIO_IMAGE_WIDTH - 1 do
        samples[i + 1] = audio.data:getSample(startSample + i) or 0
    end

    local fft = simpleFFT(samples)
    for x = 0, rules.AUDIO_IMAGE_WIDTH - 1 do
        local v = math.abs(fft[x + 1] or 0)
        local wave = samples[x + 1] or 0
        audio.imageData:setPixel(x, 0, v, v, v, 1)
        audio.imageData:setPixel(x, 1, wave * 0.5 + 0.5, 0, 0, 1)
    end

    audio.image:replacePixels(audio.imageData)
end

Shader.updateAudio = updateAudio

--- Create a project that owns several render passes.
---@param common string|nil Shared code prepended to every pass, like the Common tab.
---@return ShaderConverterProject
function ShaderConverter.newProject(common)
    local proj = { passes = {}, common = common, time = 0, frame = 0 }
    setmetatable(proj, Project)
    return proj
end

--- Set the shared code prepended to every pass added afterwards.
--- Call it before addPass, since passes are converted when they are added.
---@param self ShaderConverterProject
---@param code string|nil
function Project:setCommon(code)
    self.common = code
end

---@param options table|number|string|nil
---@param common string|nil
---@return table|number|string|nil
local function mergeCommon(options, common)
    if not common or common == "" then
        return options
    end

    local opts
    if type(options) == "table" then
        opts = {}
        for key, value in pairs(options) do
            opts[key] = value
        end
    elseif options == "auto" or options == "shadertoy" or options == "fragcoord" then
        opts = { source = options }
    elseif options ~= nil then
        opts = { hostChannel = options }
    else
        opts = {}
    end

    if opts.common == nil then
        opts.common = common
    end

    return opts
end

--- Add a render pass to the project.
---@param self ShaderConverterProject
---@param name string Pass name, for example "bufferA".
---@param code string Source code for this pass.
---@param options table|number|string|nil Same options as convert().
function Project:addPass(name, code, options)
    local shaderObj = ShaderConverter.convert(code, mergeCommon(options, self.common))
    local w, h = canvasSize()

    self.passes[#self.passes + 1] = {
        name = name,
        shaderObj = shaderObj,
        canvasA = SE.graphics.newCanvas(w, h),
        canvasB = SE.graphics.newCanvas(w, h),
        ping = true,
    }
end

--- Advance project and pass clocks.
---@param self ShaderConverterProject
---@param dt number
function Project:update(dt)
    self.time = self.time + dt
    self.frame = self.frame + 1

    for _, pass in ipairs(self.passes) do
        pass.shaderObj:update(dt)
    end
end

--- Render every pass to its own canvas, then draw the last one.
--- Earlier passes are fed to the next pass as iChannel(j-1) on ShaderToy passes
--- and as u_passj on FragCoord passes. Every pass can read its own previous
--- frame through u_main. A pass that does not bind one of those names is left
--- alone, since sending to a missing uniform throws.
---@param self ShaderConverterProject
function Project:draw()
    local w, h = canvasSize()
    local previous = SE.graphics.getCanvas()

    for i, pass in ipairs(self.passes) do
        local writeCanvas = pass.ping and pass.canvasA or pass.canvasB
        local readCanvas = pass.ping and pass.canvasB or pass.canvasA
        local target = pass.shaderObj.shader

        SE.graphics.setCanvas(writeCanvas)
        SE.graphics.clear()

        for j, prev in ipairs(self.passes) do
            if j < i then
                local prevCanvas = prev.ping and prev.canvasA or prev.canvasB
                if pass.shaderObj.source == "fragcoord" then
                    trySend(target, "u_pass" .. j, prevCanvas)
                else
                    trySend(target, "iChannel" .. (j - 1), prevCanvas)
                end
            end
        end
        trySend(target, "u_main", readCanvas)

        pass.shaderObj:apply()
        SE.graphics.rectangle("fill", 0, 0, w, h)
        pass.shaderObj:clear()
        pass.ping = not pass.ping
    end

    SE.graphics.setCanvas(previous)

    local output = self:getCanvas()
    if output then
        SE.graphics.draw(output)
    end
end

--- The canvas holding the last pass output.
--- Before the first draw it is the blank target, so it can be bound to another
--- shader right away; nil only when the project has no passes. A canvas is a
--- texture, so it can be drawn anywhere, scaled, or sent as a sampler.
---@param self ShaderConverterProject
---@return love.Canvas|nil
function Project:getCanvas()
    local finalPass = self.passes[#self.passes]
    if not finalPass then
        return nil
    end

    return finalPass.ping and finalPass.canvasB or finalPass.canvasA
end

--- Bind a texture to a sampler for every pass that declares it.
--- Use it to feed an image into a multi-pass pipeline: declare
--- `uniform sampler2D u_src;` in the passes that need it and pass the image here.
---@param self ShaderConverterProject
---@param key number|string Channel id (ShaderToy) or sampler name (FragCoord).
---@param texture table The texture to bind.
function Project:setChannel(key, texture)
    for _, pass in ipairs(self.passes) do
        local shaderObj = pass.shaderObj
        if not shaderObj.hostChannels[key] and hasUniform(shaderObj.shader, convert.slotName(key)) then
            shaderObj.textures[key] = texture
        end
    end
end

--- Release every canvas and shader owned by the project.
---@param self ShaderConverterProject
function Project:unload()
    for _, pass in ipairs(self.passes) do
        pass.canvasA:release()
        pass.canvasB:release()
        pass.shaderObj:unload()
    end

    self.passes = {}
end

ShaderConverter.Shader = Shader

ShaderConverter.Project = Project

return ShaderConverter
