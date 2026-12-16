--- GLSL text conversion for ShaderToy and FragCoord sources.

local convert = {}

--- True for a character that can appear inside a GLSL identifier.
---@param c string
---@return boolean
local function isWordChar(c)
    return c ~= "" and c:match("[%w_]") ~= nil
end

--- Test for a whole identifier, so iTime does not match iTimeDelta.
---@param code string
---@param token string
---@return boolean
local function hasToken(code, token)
    local init = 1
    while true do
        local s, e = code:find(token, init, true)
        if not s then
            return false
        end
        if not isWordChar(code:sub(s - 1, s - 1)) and not isWordChar(code:sub(e + 1, e + 1)) then
            return true
        end
        init = e + 1
    end
end

convert.hasToken = hasToken

--- Guess which host a piece of GLSL was written for.
--- Uniform families weigh more than the entry point, so a FragCoord shader that
--- still uses mainImage() but u_* names is reported as fragcoord.
---@param code string
---@param rules table
---@return string source "shadertoy" or "fragcoord"
function convert.detectSource(code, rules)
    local score = { shadertoy = 0, fragcoord = 0 }

    for _, rule in ipairs(rules.UNIFORMS) do
        if hasToken(code, rule.token) then
            score[rule.source] = score[rule.source] + 3
        end
    end

    for _, rule in ipairs(rules.SAMPLERS) do
        if hasToken(code, rule.token) then
            score[rule.source] = score[rule.source] + 3
        end
    end

    if hasToken(code, "mainImage") then
        score.shadertoy = score.shadertoy + 1
    end

    if code:find("%f[%w_]void%s+main%s*%(") then
        score.fragcoord = score.fragcoord + 1
    end

    if score.fragcoord > score.shadertoy then
        return "fragcoord"
    end

    if score.shadertoy > score.fragcoord then
        return "shadertoy"
    end

    return score.fragcoord > 0 and "fragcoord" or "shadertoy"
end

--- Collect samplers the author declared with a plain GLSL uniform statement.
---@param code string
---@return table<string, boolean>
local function collectUserSamplers(code)
    local set = {}

    for name in code:gmatch("uniform%s+sampler[%w_]*%s+([%w_]+)") do
        set[name] = true
    end

    return set
end

--- Remove declarations of uniforms the converter redeclares, so the final code
--- never carries the same variable twice.
---@param code string
---@param names table<string, boolean>
---@return string
local function stripDeclarations(code, names)
    for name in pairs(names) do
        code = code:gsub("uniform%s+[%w_]+%s+" .. name .. "%s*%[%d*%]%s*;", "")
        code = code:gsub("uniform%s+[%w_]+%s+" .. name .. "%s*;", "")
        code = code:gsub("extern%s+[%w_]+%s+" .. name .. "%s*;", "")
        code = code:gsub("out%s+vec4%s+" .. name .. "%s*;", "")
    end

    return code
end

--- How many components each uniform type holds.
local TYPE_ARITY = {
    float = 1, int = 1, bool = 1,
    vec2 = 2, vec3 = 3, vec4 = 4,
    ivec2 = 2, ivec3 = 3, ivec4 = 4,
}

--- Read the tuner defaults FragCoord keeps in a trailing comment, so a converted
--- shader starts at the values the author saw instead of zero.
---@param code string
---@return table[] tuners
local function collectTuners(code)
    local tuners = {}

    for line in code:gmatch("[^\n]+") do
        local utype, name, comment = line:match("^%s*uniform%s+([%w_]+)%s+([%w_]+)%s*;%s*//%s*(.+)$")
        local arity = utype and TYPE_ARITY[utype]
        if arity then
            local head = comment:match("^(.-)%[") or comment
            local values = {}
            for num in head:gmatch("%-?%d*%.?%d+") do
                if #values < arity then
                    values[#values + 1] = tonumber(num)
                end
            end
            if #values == arity then
                tuners[#tuners + 1] = {
                    name = name,
                    type = utype,
                    values = values,
                    integer = utype == "int" or utype == "bool" or utype:sub(1, 1) == "i",
                }
            end
        end
    end

    return tuners
end

--- Append an extern when the given token is present and not already collected.
---@param externs string[]
---@param tokens string[]
---@param token string
---@param extern string
local function addExtern(externs, tokens, token, extern)
    externs[#externs + 1] = extern
    tokens[#tokens + 1] = token
end

--- Collect extern declarations, runtime uniform tokens and texture slots.
---@param code string
---@param rules table
---@param source string
---@param userSamplers table<string, boolean>
---@return string[] externs
---@return string[] tokens
---@return table slots
local function collect(code, rules, source, userSamplers)
    local externs = {}
    local tokens = {}
    local slots = {}

    for _, rule in ipairs(rules.UNIFORMS) do
        if rule.source == source and hasToken(code, rule.token) then
            addExtern(externs, tokens, rule.token, rule.extern)
        end
    end

    for _, rule in ipairs(rules.SAMPLERS) do
        if rule.source == source and hasToken(code, rule.token) then
            addExtern(externs, tokens, rule.token, rule.extern)
            slots[rule.token] = true
        end
    end

    if source == "shadertoy" then
        for i = 0, rules.CHANNEL_COUNT - 1 do
            local name = "iChannel" .. i
            if hasToken(code, name) then
                addExtern(externs, tokens, name, "extern Image " .. name .. ";")
                slots[i] = true
            end
        end
    else
        for index in code:gmatch("%f[%w_]u_pass([%d]+)") do
            local name = "u_pass" .. index
            if not slots[name] and tonumber(index) > 0 then
                addExtern(externs, tokens, name, "extern Image " .. name .. ";")
                slots[name] = true
            end
        end
    end

    for name in pairs(userSamplers) do
        slots[name] = true
    end

    return externs, tokens, slots
end

--- Normalize the optional host-channel setting.
--- A number selects a ShaderToy channel, a string selects a FragCoord sampler.
---@param options table|number|nil
---@return table hostChannels
---@return boolean flipY
local function parseHostOptions(options)
    local set = {}
    local flipY = true

    if type(options) == "number" or type(options) == "string" then
        set[options] = true
    elseif type(options) == "table" then
        local single = options.hostChannel
        if type(single) == "number" or type(single) == "string" then
            set[single] = true
        end
        if type(options.hostChannels) == "table" then
            for _, entry in ipairs(options.hostChannels) do
                if type(entry) == "number" or type(entry) == "string" then
                    set[entry] = true
                end
            end
        end
        if options.hostFlipY == false then
            flipY = false
        end
    end

    return set, flipY
end

--- Turn a slot key into the GLSL name it uses in the shader.
---@param key number|string
---@return string
function convert.slotName(key)
    if type(key) == "number" then
        return "iChannel" .. key
    end

    return key
end

--- Find the parenthesis that closes the one at `open`.
---@param code string
---@param open integer
---@return integer|nil
local function matchParen(code, open)
    local depth = 0
    local i = open

    while i <= #code do
        local c = code:sub(i, i)
        if c == "(" then
            depth = depth + 1
        elseif c == ")" then
            depth = depth - 1
            if depth == 0 then
                return i
            end
        end
        i = i + 1
    end

    return nil
end

--- Split an argument list on top-level commas.
---@param text string
---@return string[]
local function splitArgs(text)
    local parts = {}
    local depth = 0
    local start = 1

    for i = 1, #text do
        local c = text:sub(i, i)
        if c == "(" or c == "[" or c == "{" then
            depth = depth + 1
        elseif c == ")" or c == "]" or c == "}" then
            depth = depth - 1
        elseif c == "," and depth == 0 then
            parts[#parts + 1] = text:sub(start, i - 1)
            start = i + 1
        end
    end

    parts[#parts + 1] = text:sub(start)
    return parts
end

--- Trim surrounding whitespace.
---@param text string
---@return string
local function trim(text)
    return (text:match("^%s*(.-)%s*$"))
end

--- Rewrite ES 3.00 sampling calls into LÖVE's Texel form.
--- Extra arguments (bias, lod) have no LÖVE equivalent and are dropped, which is
--- better than emitting a call the compiler rejects. Nested calls are handled.
---@param code string
---@return string
function convert.rewriteSampling(code)
    local out = {}
    local i = 1

    while true do
        local s, e, name = code:find("%f[%w_](texture%w*)%s*%(", i)
        if not s then
            out[#out + 1] = code:sub(i)
            break
        end

        local close = matchParen(code, e)
        if not close then
            out[#out + 1] = code:sub(i)
            break
        end

        out[#out + 1] = code:sub(i, s - 1)

        local inner = convert.rewriteSampling(code:sub(e + 1, close - 1))
        if name == "texture" or name == "texture2D" or name == "textureLod" then
            local args = splitArgs(inner)
            if #args >= 2 then
                out[#out + 1] = "Texel(" .. trim(args[1]) .. ", " .. trim(args[2]) .. ")"
            else
                out[#out + 1] = "Texel(" .. trim(inner) .. ")"
            end
        else
            out[#out + 1] = name .. "(" .. inner .. ")"
        end

        i = close + 1
    end

    return table.concat(out)
end

--- Rewrite texture(iChannelN, uv) into a read of the sprite's main texture.
--- Only the sampler is swapped, the UV expression is kept. The source has y up
--- and LÖVE's texture_coords has y down, so the UV y is flipped unless
--- hostFlipY is disabled.
---@param code string
---@param name string Sampler name, for example "iChannel0" or "u_tex"
---@param flipY boolean
---@return string
function convert.redirectHostChannel(code, name, flipY)
    local out, from = {}, 1

    while true do
        local callStart, commaPos = code:find("%f[%w_]texture%s*%(%s*" .. name .. "%s*,", from)
        if not callStart then
            out[#out + 1] = code:sub(from)
            break
        end
        out[#out + 1] = code:sub(from, callStart - 1)

        local depth, p = 0, commaPos + 1
        local uvEnd, callEnd = nil, nil
        while p <= #code do
            local c = code:sub(p, p)
            if c == "(" then
                depth = depth + 1
            elseif c == ")" then
                if depth == 0 then
                    callEnd = p
                    break
                end
                depth = depth - 1
            elseif c == "," and depth == 0 and not uvEnd then
                uvEnd = p - 1
            end
            p = p + 1
        end

        if not callEnd then
            out[#out + 1] = code:sub(callStart)
            break
        end

        local uv = trim(code:sub(commaPos + 1, uvEnd or callEnd - 1))
        if flipY then
            out[#out + 1] = "Texel(texture, vec2((" .. uv .. ").x, 1.0 - (" .. uv .. ").y))"
        else
            out[#out + 1] = "Texel(texture, " .. uv .. ")"
        end
        from = callEnd + 1
    end

    return table.concat(out)
end

--- Rewrite mainImage(out vec4 fragColor, in vec2 fragCoord) into effect().
--- fragCoord is rebuilt from the sprite UV, so the pass keeps screen-space
--- semantics as long as the sprite fills the canvas.
---@param code string
---@param resolution string Name of the resolution uniform, "iResolution" or "u_resolution".
---@return string
---@return integer count
local function wrapMainImage(code, resolution)
    return code:gsub("void%s+mainImage%s*%b()%s*%b{}", function(func)
        local body = func:match("%b{}"):sub(2, -2):gsub("return%s*;", "return fragColor;")
        return table.concat({
            "vec4 effect(vec4 color, Image texture, vec2 texture_coords, vec2 screen_coords)",
            "{",
            "    vec2 fragCoord = vec2(texture_coords.x * " .. resolution .. ".x, " ..
                resolution .. ".y - texture_coords.y * " .. resolution .. ".y);",
            "    vec4 seFragCoord = vec4(fragCoord, 0.0, 1.0);",
            "    vec4 fragColor = vec4(0.0);",
            body,
            "",
            "    fragColor *= vec4(1.0, 1.0, 1.0, Texel(texture, texture_coords).a);",
            "    return fragColor;",
            "}",
            "",
        }, "\n")
    end)
end

--- Rewrite void main() into effect(), keeping gl_FragCoord usable.
---@param code string
---@param resolution string Name of the resolution uniform, "iResolution" or "u_resolution".
---@return string
---@return integer count
local function wrapMain(code, resolution)
    return code:gsub("%f[%w_]void%s+main%s*%(%s*[%w_]*%s*%)%s*%b{}", function(func)
        local body = func:match("%b{}"):sub(2, -2):gsub("return%s*;", "return fragColor;")
        return table.concat({
            "vec4 effect(vec4 color, Image texture, vec2 texture_coords, vec2 screen_coords)",
            "{",
            "    vec4 seFragCoord = vec4(screen_coords.x, " .. resolution ..
                ".y - screen_coords.y, 0.0, 1.0);",
            "    vec4 fragColor = vec4(0.0);",
            body,
            "",
            "    fragColor *= vec4(1.0, 1.0, 1.0, Texel(texture, texture_coords).a);",
            "    return fragColor;",
            "}",
            "",
        }, "\n")
    end)
end

--- Wrap whichever entry point the code uses into love.graphics' effect().
---@param code string
---@param resolution string
---@return string
local function wrapAny(code, resolution)
    local wrapped, count = wrapMainImage(code, resolution)
    if count > 0 then
        return wrapped
    end

    return (wrapMain(code, resolution))
end

--- Wrap a ShaderToy shader into love.graphics' effect() entry point.
---@param code string
---@return string
function convert.wrapShaderToy(code)
    return wrapAny(code, "iResolution")
end

--- Wrap a FragCoord shader into love.graphics' effect() entry point.
--- Both main() and mainImage() are accepted, matching what fragcoord.xyz runs.
--- gl_FragCoord is redirected here, so the body keeps using it unchanged.
---@param code string
---@return string
function convert.wrapFragCoord(code)
    return wrapAny(code, "u_resolution")
end

---@class ShaderConverterResult
---@field code string
---@field externs string
---@field source string
---@field runtimeFlags table
---@field uniforms string[]
---@field slots table
---@field hostChannels table
---@field tuners table[]
---@field common string|nil

--- Convert host GLSL into a LÖVE-ready shader source.
---@param shadercode string
---@param rules table
---@param options table|number|string|nil
---@return ShaderConverterResult
function convert.convert(shadercode, rules, options)
    if type(options) == "string" and (options == "auto" or options == "shadertoy" or options == "fragcoord") then
        options = { source = options }
    elseif type(options) ~= "table" then
        options = { hostChannel = options }
    end

    local common = options.common
    if type(common) ~= "string" or common == "" then
        common = nil
    else
        shadercode = common .. "\n" .. shadercode
    end

    local source = options.source
    if type(source) ~= "string" or source == "auto" or source == "" then
        source = convert.detectSource(shadercode, rules)
    end
    source = source:lower()

    if source ~= "shadertoy" and source ~= "fragcoord" then
        error("ShaderConverter: unknown source '" .. tostring(source) ..
              "', expected shadertoy, fragcoord or auto", 3)
    end

    local userSamplers = collectUserSamplers(shadercode)
    local externs, tokens, slots = collect(shadercode, rules, source, userSamplers)

    local baseToken = source == "shadertoy" and "iResolution" or "u_resolution"
    local hasBase = false
    for _, token in ipairs(tokens) do
        if token == baseToken then
            hasBase = true
            break
        end
    end
    if not hasBase then
        local baseExtern = source == "shadertoy"
            and "extern vec3 iResolution;"
            or "extern vec2 u_resolution;"
        table.insert(externs, 1, baseExtern)
        table.insert(tokens, 1, baseToken)
    end

    local provided = { fragColor = true }
    for _, token in ipairs(tokens) do
        provided[token] = true
    end

    local code = stripDeclarations(shadercode, provided)

    for _, rule in ipairs(rules.CLEANUP) do
        code = code:gsub(rule.pattern, rule.replacement)
    end

    local hostChannels, flipY = parseHostOptions(options)

    if source == "shadertoy" then
        code = convert.wrapShaderToy(code)
    else
        code = convert.wrapFragCoord(code)
    end

    for key in pairs(hostChannels) do
        code = convert.redirectHostChannel(code, convert.slotName(key), flipY)
    end

    code = convert.rewriteSampling(code)
    code = code:gsub("%f[%w_]gl_FragCoord", "seFragCoord")
    code = code:gsub("%f[%w_]gl_FragColor", "fragColor")

    local runtimeFlags = {}
    for _, token in ipairs(tokens) do
        runtimeFlags[token] = true
    end

    for key in pairs(hostChannels) do
        local name = convert.slotName(key)
        slots[key] = nil
        if not code:find(name, 1, true) then
            for i = #externs, 1, -1 do
                if externs[i] == "extern Image " .. name .. ";" then
                    table.remove(externs, i)
                    break
                end
            end
            for i = #tokens, 1, -1 do
                if tokens[i] == name then
                    table.remove(tokens, i)
                    runtimeFlags[name] = nil
                    break
                end
            end
        end
    end

    local externText = table.concat(externs, "\n")

    return {
        code = externText .. "\n" .. code,
        externs = externText,
        source = source,
        runtimeFlags = runtimeFlags,
        uniforms = tokens,
        slots = slots,
        hostChannels = hostChannels,
        tuners = collectTuners(shadercode),
        common = common,
    }
end

return convert
