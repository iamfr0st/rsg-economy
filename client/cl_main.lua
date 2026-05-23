local RSGCore = exports['rsg-core']:GetCoreObject()

local function toAlias(name)
    name = tostring(name or ''):lower()
    name = name:gsub('[%s%-]+', '_')
    name = name:gsub('^_+', ''):gsub('_+$', '')
    return name
end

local function detectState()
    return exports['rsg-economy']:getState()
end

local function getRegionContext()
    local st = detectState()
    if not st or not st.hash or not st.name then
        return nil, nil, nil
    end

    return st.hash, toAlias(st.name), st.name
end

lib.callback.register('rsg-economy:getRegionHash', function()
    local hash, alias = getRegionContext()
    return hash, alias
end)

lib.callback.register('rsg-economy:getRegionInfo', function()
    return getRegionContext()
end)

lib.callback.register('rsg-economy:getRegionContext', function()
    return getRegionContext()
end)

RegisterCommand('checkregion', function()
    local st = detectState()
    exports['rsg-economy']:debugDump()

    if not lib or not lib.notify then
        return print('[rsg-economy] ox_lib notify missing; cannot show UI message.')
    end

    if st then
        lib.notify({
            title = 'Economy',
            description = ('State: %s | Alias: %s | Hash: 0x%X'):format(st.name, toAlias(st.name), st.hash),
            type = 'inform'
        })
    else
        lib.notify({
            title = 'Economy',
            description = 'Unable to detect your State.',
            type = 'error'
        })
    end
end, false)

RegisterCommand('zonepeek', function()
    local p = PlayerPedId()
    local c = GetEntityCoords(p)
    local native = 0x43AD8FC02B429D33

    local function q(t)
        local ok, ret = pcall(Citizen.InvokeNative, native, c.x, c.y, c.z, t, Citizen.ResultAsInteger())
        if ok and ret then return ret end
        ok, ret = pcall(Citizen.InvokeNative, native, c.x, c.y, c.z, t)
        return ok and ret or 0
    end

    print(('[zonepeek] @ (%.2f, %.2f, %.2f)'):format(c.x, c.y, c.z))
    for _, t in ipairs({ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12 }) do
        local h = q(t)
        if h ~= 0 then print(('[zonepeek] type=%d -> 0x%X'):format(t, h)) end
    end
end, false)

RegisterCommand('hello', function()
    if lib and lib.notify then
        lib.notify({
            title = 'Economy',
            description = 'Howdy, partner! The economy resource is running.',
            type = 'inform'
        })
    end
    print('Player executed /hello command.')
end, false)
