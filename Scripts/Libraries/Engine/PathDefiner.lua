local GAME_SHADER_ROOT = "Game/Shaders/"
local MAIN_SHADER_ROOT = "Scripts/Shaders/"
local SHADER_ROOTS = { GAME_SHADER_ROOT, MAIN_SHADER_ROOT, "Shaders/" }
local SHADER_EXTENSIONS = { ".glsl", ".vs", ".fs", ".vert", ".frag", ".lua" }

local function findkeys(t)
    local keys = {}
    for k, _ in pairs(t) do
        table.insert(keys, k)
    end
    return keys
end

local function get_lib_extension()
    local os_name = love.system.getOS()
    if os_name == "Windows" then
        return ".dll"
    elseif os_name == "Linux" or os_name == "Android" then
        return ".so"
    elseif os_name == "macOS" or os_name == "iOS" then
        return ".dylib"
    else
        return ".so"
    end
end

local function load_dynamic_library(path)
    local ext = get_lib_extension()
    local ffi = require("ffi")

    local possible_paths = {
        path .. ext,
        "Resources/Libs/" .. path .. ext,
        "./" .. path .. ext,
        "./Resources/Libs/" .. path .. ext,
    }

    if ext == ".so" or ext == ".dylib" then
        table.insert(possible_paths, "Resources/Libs/lib" .. path .. ext)
        table.insert(possible_paths, "./lib" .. path .. ext)
    end

    local last_error = nil
    for _, full_path in ipairs(possible_paths) do
        local success, result = pcall(ffi.load, full_path)
        if success then
            return result, full_path
        else
            last_error = result
        end
    end

    error(string.format("Failed to load dynamic library '%s'\nTried paths: %s\nLast error: %s",
        path, table.concat(possible_paths, ", "), last_error or "unknown"), 2)
end

local function normalize_path(path)
    return path:gsub("[/\\]", ".")
end

local function file_exists(path)
    if (not path) or (path == "") then
        return false
    end

    local ok, info = pcall(function()
        return love.filesystem.getInfo(path)
    end)
    if (ok and info) then
        return true
    end

    local readable, data = pcall(function()
        return love.filesystem.read(path, 1)
    end)
    return (readable and data ~= nil)
end

---@param path string
---@return boolean
local function looks_like_shader_file(path)
    if (#path == 0 or #path > 260) then return false end
    if (path:find("[%s\r\n]")) then return false end

    local lower = path:lower()
    for _, extension in ipairs(SHADER_EXTENSIONS) do
        if (lower:sub(-#extension) == extension) then return true end
    end
    return false
end

---@param path string
---@return string
local function strip_shader_extension(path)
    local lower = path:lower()
    for _, extension in ipairs(SHADER_EXTENSIONS) do
        if (lower:sub(-#extension) == extension) then
            return path:sub(1, #path - #extension)
        end
    end
    return path
end

---Resolve a shader file against both shader roots: `Game/Shaders/` wins over
---`Scripts/Shaders/`, so a project can ship its own copy without touching the
---engine folder. Accepts the prefix or not (`Game/Shaders/X.glsl`,
---`Scripts/Shaders/X.glsl`, `X.glsl`). Returns nil for anything that is not a
---shader file path, inline GLSL included, so callers can pass source through.
---@param path any
---@return string|nil resolved Existing path to hand to LÖVE, or nil.
function ResolveShaderPath(path)
    if (type(path) ~= "string") then return nil end

    local cleaned = path:gsub("\\", "/")
    if (not looks_like_shader_file(cleaned)) then return nil end

    local relative = cleaned
    local rooted = false
    for _, prefix in ipairs(SHADER_ROOTS) do
        if (relative:sub(1, #prefix) == prefix) then
            relative = relative:sub(#prefix + 1)
            rooted = true
            break
        end
    end

    if (relative ~= "") then
        local game_path = GAME_SHADER_ROOT .. relative
        if (file_exists(game_path)) then return game_path end

        local main_path = MAIN_SHADER_ROOT .. relative
        if (file_exists(main_path)) then return main_path end
    end

    if (not rooted and file_exists(cleaned)) then return cleaned end

    return nil
end

---Import file from the specified path: Lua scripts, shaders, or dynamic libraries.
---@param path string Dot-notation path relative to the project root.
---@param type? string "default"/"lua" -> Scripts.Libraries.*, "shader" -> Game/Shaders/, then Scripts/Shaders/, "dll" -> Resources.Libs.*
---@return any The loaded module, shader, or dynamic library.
function ImportFile(path, type)
    if (not path) then
        error("ImportFile: path must be a non-empty string", 2)
    end
    if (path:match("^%s*$")) then
        error("ImportFile: path cannot be empty or whitespace", 2)
    end

    if (path:find("[/\\]")) then
        print("find slash in path, " .. path)
        path = normalize_path(path)
        print("normalize path to " .. path)
    end

    if (path:match("%.dll$") or path:match("%.so$") or path:match("%.dylib$")) then
        return load_dynamic_library(path:gsub("%.[^%.]+$", ""))
    end

    local path_type = {
        ["default"] = "Scripts.Libraries.",
        ["shader"] = "Scripts.Shaders.",
        ["dll"] = "Resources.Libs.",
        ["lua"] = "Scripts.Libraries.",
    }

    local respath
    if (not type or type == "") then
        respath = "Scripts.Libraries." .. path
    else
        local prefix = path_type[type:lower()]
        if (not prefix) then
            error(string.format("ImportFile: unsupported type '%s'. Supported: %s",
                type, table.concat(findkeys(path_type), ", ")), 2)
        end
        respath = prefix .. path
    end

    if (type and type:lower() == "shader") then
        local normalized_path = strip_shader_extension(path):gsub("%.", "/")
        local shader_path, shader_code = nil, nil

        for _, extension in ipairs({ ".glsl", ".lua" }) do
            shader_path = ResolveShaderPath(normalized_path .. extension)
            if (shader_path) then break end
        end
        if (shader_path) then
            shader_code = love.filesystem.read(shader_path)
        end

        if (not shader_code) then
            error(string.format("ImportFile: shader file not found for '%s'\nTried: %s",
                path, table.concat({
                    GAME_SHADER_ROOT .. normalized_path .. ".glsl",
                    MAIN_SHADER_ROOT .. normalized_path .. ".glsl",
                    GAME_SHADER_ROOT .. normalized_path .. ".lua",
                    MAIN_SHADER_ROOT .. normalized_path .. ".lua",
                }, ", ")), 2)
        end

        local success, result = pcall(love.graphics.newShader, shader_code)
        if (not success) then
            error(string.format("ImportFile: failed to compile shader '%s'\nError: %s",
                path, result), 2)
        end
        return result
    end

    if (type and type:lower() == "dll") then
        return load_dynamic_library(respath)
    end

    local success, result = pcall(require, respath)
    if (not success) then
        error(string.format("ImportFile: failed to load '%s' (type: %s)\nError: %s",
            path, type or "default", result), 2)
    end

    return result
end

---Escape Lua pattern magic characters so a plain string can be embedded into a
---pattern safely (dots, dashes, parens, etc. won't be interpreted as pattern).
---@param path table
local function escape_pattern(path)
    return (path:gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1"))
end

---Remove a module and all of its loaded sub-modules from package.loaded.
---This is more reliable than enumerating .lua files on disk: it only touches
---modules that were actually loaded (via require or ImportFile) and clears the
---whole tree in one pass, without needing to know the file layout in advance.
---@param module_name string Dot-notation module name, e.g. "Scripts.Libraries.Battle"
function ClearModuleTree(module_name)
    if (not module_name or module_name == "") then
        return
    end
    local child_pattern = "^" .. escape_pattern(module_name) .. "%."
    for key in pairs(package.loaded) do
        if (type(key) == "string" and (key == module_name or key:match(child_pattern))) then
            package.loaded[key] = nil
        end
    end
end

---Remove every loaded Game-area module from package.loaded, so the next require
---re-executes the file from disk (a SECOND root, separate from Scripts.Libraries).
---Prefer the narrow `sub_root` form (e.g. `ClearGameTree("Souls")`) so unrelated
---content keeps its cache entry.
---@param sub_root string|nil Sub-tree inside the Game area; nil clears all of Game.
function ClearGameTree(sub_root)
    if (sub_root) and (sub_root ~= "") then
        ClearModuleTree("Game." .. sub_root)
    else
        ClearModuleTree("Game")
    end
end
