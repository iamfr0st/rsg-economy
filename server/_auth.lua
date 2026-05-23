local RSGCore = exports['rsg-core']:GetCoreObject()

local function isAdminOverride(src, perm)
    if src == 0 then
        return true
    end

    if perm and IsPlayerAceAllowed(src, perm) then
        return true
    end

    if Config and Config.AcePermission and IsPlayerAceAllowed(src, Config.AcePermission) then
        return true
    end

    return IsPlayerAceAllowed(src, 'group.admin')
end

local function isRegionGovernorSourceOfTruth(src, regionName)
    regionName = RSGEcon.NormalizeName(regionName)

    local ok, res = pcall(function()
        if exports['rsg-governor'] and exports['rsg-governor'].IsRegionGovernor then
            return exports['rsg-governor']:IsRegionGovernor(src, regionName)
        end
    end)
    if ok and res ~= nil then
        return res == true
    end

    if IsPlayerAceAllowed(src, ('role.governor.%s'):format(regionName)) then
        return true
    end

    return false
end

local function CanActOnRegion(src, targetRegion, perm)
    if not targetRegion or targetRegion == '' then
        return false
    end

    targetRegion = RSGEcon.NormalizeName(targetRegion)
    if isAdminOverride(src, perm) then
        return true
    end

    return isRegionGovernorSourceOfTruth(src, targetRegion)
end

local function GetPlayerRegionAlias(src)
    local region = RSGEcon.GetPlayerRegion(src)
    if region and region.alias and region.alias ~= '' then
        return region.alias
    end

    return nil
end

exports('CanActOnRegion', CanActOnRegion)
exports('GetPlayerRegionAlias', GetPlayerRegionAlias)
exports('GetPlayerRegionContext', function(src)
    return RSGEcon.GetPlayerRegion(src)
end)
