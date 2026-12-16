---@class LocalizeModule
local localize = {}
local dkjson = ImportFile("Utils.dkjson")
localize.currentLanguage = nil

local ROOT_LOCALIZATION = "Localization/"
local GAME_LOCALIZATION = "Game/Localization/"
local LAYER_PATHS = { GAME_LOCALIZATION, ROOT_LOCALIZATION }
local LAYER_KEYS = { "game", "root" }
local LANGUAGE_EXTENSION = ".json"

local function languageFileName(language)
    return tostring(language) .. ".json"
end

--- Read a file, tolerating a missing one (returns nil) and reporting real IO errors.
---@param path string
local function readFileOrNil(path)
    local ok, content = pcall(love.filesystem.read, path)
    if (not ok) then
        print("[L10N WARNING] Failed reading " .. path .. ": " .. tostring(content))
        return nil
    end
    return content
end

--- A layer path without its trailing slash, the form filesystem calls expect.
---@param path string
---@return string
local function directoryOf(path)
    return (path:gsub("/+$", ""))
end

--- Language codes available in one layer directory, file names without the extension.
---@param path string Layer path, trailing slash optional.
---@return table codes Sorted; empty when the directory is missing or unreadable.
local function scanLayer(path)
    local directory = directoryOf(path)
    local ok, items = pcall(love.filesystem.getDirectoryItems, directory)
    if (not ok) or (type(items) ~= "table") then
        return {}
    end

    local codes = {}
    for i = 1, #items do
        local name = items[i]
        if (type(name) == "string") and (#name > #LANGUAGE_EXTENSION) and
            (name:lower():sub(-#LANGUAGE_EXTENSION) == LANGUAGE_EXTENSION) then
            local info = love.filesystem.getInfo(directory .. "/" .. name)
            if (info) and (info.type == "file") then
                codes[#codes + 1] = name:sub(1, #name - #LANGUAGE_EXTENSION)
            end
        end
    end

    table.sort(codes)
    return codes
end

--- True for tables merged key-by-key instead of overwritten: anything holding
--- at least one non-numeric key. Arrays are replaced whole.
---@param value table
---@return boolean
local function isMergeableMap(value)
    if (type(value) ~= "table") then return false end
    for k in pairs(value) do
        if (type(k) ~= "number") then return true end
    end
    return false
end

--- Overlay `patch` onto `base` (mutates and returns `base`).
---@param base table
---@param patch table
---@return table
local function mergeInto(base, patch)
    for k, v in pairs(patch) do
        if (isMergeableMap(v) and isMergeableMap(base[k])) then
            mergeInto(base[k], v)
        else
            base[k] = v
        end
    end
    return base
end

--- Load every existing layer of a language and merge them, Game side winning.
---@param language string Language code, e.g. "en" or "zh_CN".
---@return table|nil file The merged translation table.
---@return string|nil primary Path of the highest priority layer that was used.
---@return table|nil sources Every layer path that contributed, highest priority first.
local function loadLanguage(language)
    if (type(language) ~= "string") or (language == "") then
        return nil, nil, nil
    end

    local file_name = languageFileName(language)
    local layers = {}

    for i = 1, #LAYER_PATHS do
        local path = LAYER_PATHS[i] .. file_name
        local content = readFileOrNil(path)
        if (content) then
            local decoded, pos, parseErr = dkjson.decode(content)
            if (type(decoded) == "table") then
                layers[#layers + 1] = { table = decoded, path = path }
            else
                print("[L10N WARNING] JSON parse error at position " .. tostring(pos) ..
                      " in " .. path .. ": " .. tostring(parseErr) .. " (layer skipped)")
            end
        end
    end

    if (#layers == 0) then
        return nil, nil, nil
    end

    local merged = layers[#layers].table
    for i = #layers - 1, 1, -1 do
        mergeInto(merged, layers[i].table)
    end

    local sources = {}
    for i = 1, #layers do
        sources[i] = layers[i].path
    end

    return merged, sources[1], sources
end

--- Path of the highest priority existing layer, hinting where a language comes from.
---@param language string
---@return string
function localize.GetLanguagePath(language)
    local _, primary = loadLanguage(language)
    return primary or (ROOT_LOCALIZATION .. languageFileName(language))
end

--- Every layer that contributes to the currently loaded language, highest priority first.
---@return table paths Possibly empty when nothing is loaded.
function localize.GetSources()
    return localize.sources or {}
end

--- Every language shipped by either localization layer, each counted once even when
--- both layers hold a file for it. Reads the folders only; nothing is loaded.
---@return number count How many distinct languages exist.
---@return table languages Sorted language codes, file names without the extension.
---@return table layers Per code: `{ game = true, root = true }` marks the layers holding it.
function localize.GetLanguages()
    local languages, seen, layers = {}, {}, {}

    for i = 1, #LAYER_PATHS do
        local layerKey = LAYER_KEYS[i]
        local codes = scanLayer(LAYER_PATHS[i])
        for j = 1, #codes do
            local code = codes[j]
            if (not seen[code]) then
                seen[code] = true
                languages[#languages + 1] = code
            end
            if (not layers[code]) then
                layers[code] = {}
            end
            layers[code][layerKey] = true
        end
    end

    table.sort(languages)
    return #languages, languages, layers
end

--- Merge every layer of `language` into `localize.file`.
---@return boolean ok True when at least one usable layer was found.
local function applyLanguage(language)
    local file, primary, sources = loadLanguage(language)
    if (not file) then return false end
    localize.file = file
    localize.currentFile = primary
    localize.sources = sources
    return true
end

function localize.setFile(language)
    if (type(language) ~= "string") then
        print("[L10N WARNING] Invalid language file.")
        return
    end

    localize.currentLanguage = language

    if (applyLanguage(language)) then
        print("[L10N] L10n has started successfully, using language: " .. language ..
              " (" .. table.concat(localize.sources, " > ") .. ")")
    else
        local err = "Could not read " .. languageFileName(language) ..
                    " (no usable layer in " .. GAME_LOCALIZATION .. " or " .. ROOT_LOCALIZATION .. ")"
        print("[L10N WARNING] Invalid language file.\n               Using default language. (en)\n[L10N Error]   " .. err)
        if (applyLanguage("en")) then
            print("[L10N] Fallback language loaded: en (" .. table.concat(localize.sources, " > ") .. ")")
        end
    end
end

function localize.reload()
    if localize.currentLanguage then
        print("[L10N] Reloading localization: " .. localize.currentLanguage)
        localize.setFile(localize.currentLanguage)
    else
        print("[L10N WARNING] No language loaded to reload.")
    end
end

function localize.localizeText(elements, formats)
    local file = localize.file
    if not file then
        if applyLanguage("en") then
            file = localize.file
        else
            print("[L10N WARNING] Could not load default localization.")
            return nil
        end
    end
    if (not file) then return end

    local key
    if type(elements) == "string" then
        key = elements
    elseif type(elements) == "table" then
        local parts = {}
        for i = 1, #elements do
            if type(elements[i]) == "string" then
                table.insert(parts, elements[i])
            end
        end
        if #parts > 0 then
            key = table.concat(parts, ".")
        else
            print("[L10N WARNING] Invalid localization key table.")
            return nil
        end
    else
        print("[L10N WARNING] Invalid localization key.")
        return nil
    end

    local current = file[key]

    if current == nil then
        print("[L10N WARNING] Missing localization key: " .. tostring(elements))
        return nil
    end

--- string.format substitution (%s, %d, %f, %x, ...); failures keep the raw text
---@param text string
---@return string
    local function applyFormats(text)
        if formats == nil then
            return text
        end
        if type(formats) ~= "table" then
            formats = { formats }
        end

        local ok, result = pcall(string.format, text, unpack(formats))
        if ok then
            return result
        else
            print("[L10N WARNING] string.format failed for key: " .. tostring(elements) .. " (" .. tostring(result) .. ")")
            return text
        end
    end

    if type(current) == "string" then
        return applyFormats(current)

    elseif type(current) == "table" then
        if formats ~= nil then
            local result = {}
            for i = 1, #current do
                if type(current[i]) == "string" then
                    result[i] = applyFormats(current[i])
                else
                    result[i] = current[i]
                end
            end
            return result
        end

        return current

    else
        print("[L10N WARNING] Invalid localization value for key: " .. tostring(elements))
        return nil
    end
end

return localize
