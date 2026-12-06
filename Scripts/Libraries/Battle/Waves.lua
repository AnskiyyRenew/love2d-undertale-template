local wave = {
    ENDED = false,
    _paths = {},
    objects = {}
}

--- Take `obj` out of the wave's object list. Safe to call when it is not there.
---@param obj table
---@return boolean removed
function wave.Remove(obj)
    local removed = false
    local list = wave.objects

    for i = #list, 1, -1
    do
        if (list[i] == obj) then
            table.remove(list, i)
            removed = true
        end
    end

    return removed
end

--- Register an object with the wave. From then on `obj:Destroy()` also takes it
--- out of `wave.objects`, so no wave has to sweep the list by hand.
--- Call it AFTER assigning a custom `obj.Destroy` -- the method found at this
--- moment is the one kept and called.
---@param obj table Any object with an optional `Destroy` method (a sprite or a plain table).
---@return table obj
function wave.Add(obj)
    if (type(obj) ~= "table") then return obj end

    table.insert(wave.objects, obj)

    local base_destroy = obj.Destroy
    if (type(base_destroy) == "function" and not obj._wave_tracked) then
        obj._wave_tracked = true

        obj.Destroy = function (self, ...)
            wave.Remove(self)

            if (self._wave_destroyed) then return end
            self._wave_destroyed = true

            if (type(base_destroy) == "function") then
                return base_destroy(self, ...)
            end
        end
    end

    return obj
end

--- Destroys all wave objects, unloads their modules and marks the wave ended.
function wave.EndWave()
    if (wave.ENDED) then return end

    -- Detach the list first, so the Destroy wrappers installed by wave.Add
    -- remove from a fresh (empty) table instead of the one being iterated.
    local objects = wave.objects
    wave.objects = {}

    for i = #objects, 1, -1
    do
        local obj = objects[i]
        if (obj and obj.Destroy) then
            obj:Destroy()
        end
    end

    for i = #wave._paths, 1, -1
    do
        local p = wave._paths[i]
        package.loaded["Scripts.Libraries." .. p] = nil
        wave._paths[i] = nil
    end
    wave.ENDED = true
end

--- Loads a wave module once and records its path for later cleanup.
---@param path string
---@return table|nil
function wave.Import(path)
    local lib
    local ok, err = pcall(function ()
        lib = ImportFile(path)
    end)

    if (not ok) then
        print("[Battle - Waves] Error: " .. err)
    else
        local _add = true
        for _, v in ipairs(wave._paths)
        do
            if (v == path) then
                _add = false
            end
        end

        if (_add) then
            table.insert(wave._paths, path)
        end

        return lib
    end
end

return wave
