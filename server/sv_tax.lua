local RSGCore = exports['rsg-core']:GetCoreObject()

local function notify(src, desc, type_)
    RSGEcon.Notify(src, 'Economy', desc, type_, 6000)
end

local function resolveTargetRegion(src, regionArg)
    if not regionArg or regionArg == 'here' then
        local context = RSGEcon.GetPlayerRegion(src)
        return context and context.alias or nil
    end

    return RSGEcon.NormalizeName(regionArg)
end

RSGCore.Commands.Add('settax', 'Set regional taxes (governor / owner only)', {
    { name = 'region', help = 'regionName or "here"' },
    { name = 'category', help = 'property | trade | sales | service' },
    { name = 'percent', help = 'tax percent (number)' }
}, true, function(source, args)
    local src = source
    local regionName = resolveTargetRegion(src, args[1])
    local category = tostring(args[2] or ''):lower()
    local percent = tonumber(args[3])

    if not regionName or not percent or category == '' then
        return notify(src, 'Usage: /settax [regionName|here] [category] [percent]', 'error')
    end

    if not exports['rsg-economy']:CanActOnRegion(src, regionName, 'command.settax') then
        return notify(src, ('Not authorized to change taxes for "%s".'):format(regionName), 'error')
    end

    RSGEcon.SetTaxRate(regionName, category, percent)
    notify(src, ('Set %s tax for "%s" to %s%%.'):format(RSGEcon.NormalizeCategory(category), regionName, tostring(percent)), 'success')
end, 'user')

RSGCore.Commands.Add('cleartax', 'Clear regional taxes (governor / owner only)', {
    { name = 'region', help = 'regionName or "here"' },
    { name = 'category', help = 'property | trade | sales | service | all' }
}, true, function(source, args)
    local src = source
    local regionName = resolveTargetRegion(src, args[1])
    local category = tostring(args[2] or 'all'):lower()

    if not regionName then
        return notify(src, 'Usage: /cleartax [regionName|here] [category|all]', 'error')
    end

    if not exports['rsg-economy']:CanActOnRegion(src, regionName, 'command.cleartax') then
        return notify(src, ('Not authorized to clear taxes for "%s".'):format(regionName), 'error')
    end

    RSGEcon.ClearTaxRate(regionName, category)
    notify(src, ('Cleared %s tax for "%s".'):format(category, regionName), 'success')
end, 'user')

RSGCore.Commands.Add('gettax', 'Check taxes for a region', {
    { name = 'region', help = 'regionName or "here"' }
}, false, function(source, args)
    local src = source
    local regionName = resolveTargetRegion(src, args[1])
    if not regionName then
        return notify(src, 'Could not determine your region. Move a bit and try again.', 'error')
    end

    local t = RSGEcon.GetTaxProfile(regionName)
    notify(src, ('Taxes for "%s" -> Property: %s%% | Trade: %s%% | Sales: %s%% | Service: %s%%')
        :format(regionName, t.property or 0, t.trade or 0, t.sales or 0, t.service or 0), 'inform')
end, 'user')

RSGCore.Commands.Add('debugtax', 'Debug tax calculation', {
    { name = 'region', help = 'regionName or "here"' },
    { name = 'category', help = 'property | trade | sales | service' },
    { name = 'base', help = 'base amount (default 10)' }
}, false, function(source, args)
    local src = source
    local regionName = resolveTargetRegion(src, args[1])
    local category = tostring(args[2] or 'sales'):lower()
    local base = tonumber(args[3] or 10) or 10

    if not regionName then
        return notify(src, 'Could not determine your region for debugtax.', 'error')
    end

    local calc = RSGEcon.CalculateTax(regionName, base, category, { source = src })
    notify(src, ('[debugtax] reg=%s cat=%s pct=%.2f base=%.2f tax=%.2f total=%.2f mode=%s')
        :format(regionName, category, calc.percent or 0, base, calc.tax or 0, calc.total or 0, calc.mode or 'add'), 'inform')
end, 'user')

exports('ApplyTaxByRegionName', function(regionName, category, basePrice, quantity)
    local amount = (tonumber(basePrice or 0) or 0) * (tonumber(quantity or 1) or 1)
    return RSGEcon.CalculateTax(regionName, amount, category, {})
end)

exports('ApplyTaxForPlayerRegion', function(src, category, basePrice, quantity)
    local context = RSGEcon.GetPlayerRegion(src)
    local amount = (tonumber(basePrice or 0) or 0) * (tonumber(quantity or 1) or 1)
    return RSGEcon.CalculateTax(context and context.alias or 'unknown', amount, category, { source = src })
end)

exports('GetTaxProfile', function(regionName)
    return RSGEcon.GetTaxProfile(regionName)
end)
