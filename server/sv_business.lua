local RSGCore = exports['rsg-core']:GetCoreObject()

local function normRegion(value)
    return RSGEcon.NormalizeName(value)
end

local function getHereRegionAlias(src)
    local ok, alias = pcall(function()
        return exports['rsg-economy']:GetPlayerRegionAlias(src)
    end)
    if ok and alias and alias ~= '' then
        return alias
    end
    return nil
end

local function getBusinessRow(citizenid, regionName)
    return RSGEcon.ResolveBusiness(citizenid, regionName)
end

local function upsertBusiness(citizenid, regionName, name, licenseType, vat)
    return RSGEcon.SetBusiness(citizenid, {
        citizenid = citizenid,
        region_name = regionName,
        business_name = name,
        license_type = licenseType,
        vat_registered = vat,
        business_id = ('biz_%s_%s'):format(normRegion(regionName), citizenid),
    })
end

local function clearBusiness(citizenid, regionName)
    return RSGEcon.DeleteBusiness(citizenid, regionName)
end

local function getMoneyType()
    return (Config and Config.Business and Config.Business.PermitMoneyType) or 'cash'
end

local function getResidencyDocName()
    return (Config and Config.ResidencyTax and Config.ResidencyTax.DocItem) or 'residency_document'
end

local function getPermitItemName()
    return (Config and Config.Business and Config.Business.PermitItem) or 'business_permit'
end

local function normalizeRegion(regionName)
    return RSGEcon.NormalizeName(regionName)
end

local function getMatchingResidencyDocument(src, citizenid, regionName)
    local documents = exports['rsg-inventory']:GetItemsByName(src, getResidencyDocName()) or {}
    local normalizedRegion = normalizeRegion(regionName)

    for _, document in ipairs(documents) do
        local info = document and (document.info or document.metadata) or {}
        local docCitizenId = tostring(info.citizenid or '')
        local docRegion = normalizeRegion(info.region_alias or info.region_name)

        if docCitizenId == citizenid and docRegion == normalizedRegion then
            return document, info
        end
    end

    return nil, nil
end

local function getMatchingBusinessPermit(src, filters)
    filters = filters or {}
    local permits = exports['rsg-inventory']:GetItemsByName(src, getPermitItemName()) or {}
    local expectedBusinessId = tostring(filters.business_id or '')
    local expectedMarketId = tostring(filters.market_id or '')
    local expectedCitizenId = tostring(filters.citizenid or '')
    local expectedLicenseType = tostring(filters.license_type or '')
    local expectedRegion = normalizeRegion(filters.region_name)

    for _, permit in ipairs(permits) do
        local info = permit and (permit.info or permit.metadata) or {}
        local permitBusinessId = tostring(info.business_id or '')
        local permitMarketId = tostring(info.market_id or '')
        local permitCitizenId = tostring(info.citizenid or '')
        local permitLicenseType = tostring(info.license_type or '')
        local permitRegion = normalizeRegion(info.region_alias or info.region_name)

        if (expectedBusinessId == '' or permitBusinessId == expectedBusinessId)
            and (expectedMarketId == '' or permitMarketId == expectedMarketId)
            and (expectedCitizenId == '' or permitCitizenId == expectedCitizenId)
            and (expectedLicenseType == '' or permitLicenseType == expectedLicenseType)
            and (expectedRegion == '' or permitRegion == expectedRegion) then
            return permit, info
        end
    end

    return nil, nil
end

local function ensurePermitItem(src, metadata)
    local existing = getMatchingBusinessPermit(src, metadata)
    if existing then
        return true
    end

    local ok, result = pcall(function()
        return exports['rsg-inventory']:AddItem(src, getPermitItemName(), 1, false, metadata, 'Business permit')
    end)

    if ok and result then
        return true
    end

    ok, result = pcall(function()
        return exports['rsg-inventory']:AddItem(src, getPermitItemName(), 1, metadata)
    end)

    return ok and result or false
end

local function registerBusinessPermit(data)
    data = data or {}

    local src = tonumber(data.source or data.src or 0) or 0
    local regionName = normalizeRegion(data.region_name)
    local marketId = tostring(data.market_id or '')
    local businessName = tostring(data.business_name or 'Market Stall')
    local licenseType = tostring(data.license_type or 'market_stall')
    local fee = tonumber(data.fee or 200) or 200
    local metadata = type(data.metadata) == 'table' and data.metadata or {}

    if src <= 0 or regionName == '' or marketId == '' then
        return { ok = false, code = 'invalid_request', message = 'Missing permit registration details.' }
    end

    local Player = RSGCore.Functions.GetPlayer(src)
    if not Player then
        return { ok = false, code = 'player_not_found', message = 'Player not found.' }
    end

    local citizenid = Player.PlayerData.citizenid
    if not exports['rsg-economy']:IsPlayerResidentOfRegion(src, regionName) then
        return { ok = false, code = 'not_resident', message = 'You must be a resident of this region to register a market business.' }
    end

    local residencyDocument = getMatchingResidencyDocument(src, citizenid, regionName)
    if not residencyDocument then
        return { ok = false, code = 'missing_residency_document', message = 'You need a residency document that matches the stall region.' }
    end

    local businessId = tostring(data.business_id or ('biz_market_' .. marketId))
    local existingBusiness = RSGEcon.ResolveBusiness(citizenid, regionName)
    if existingBusiness and tostring(existingBusiness.business_id or '') ~= businessId then
        return {
            ok = false,
            code = 'business_already_registered',
            message = 'You already have another registered business in this region.',
        }
    end

    local existingPermit = getMatchingBusinessPermit(src, {
        business_id = businessId,
        market_id = marketId,
        citizenid = citizenid,
        region_name = regionName,
        license_type = licenseType,
    })

    if existingPermit then
        local business = RSGEcon.ResolveBusiness(businessId, regionName) or RSGEcon.ResolveBusiness(citizenid, regionName)
        return {
            ok = true,
            code = 'already_registered',
            message = 'You already have a valid business permit for this market stall.',
            business = business,
        }
    end

    local moneyType = tostring(data.money_type or getMoneyType())
    local balance = tonumber(Player.PlayerData.money[moneyType] or 0) or 0
    if balance < fee then
        return { ok = false, code = 'insufficient_funds', message = ('You need $%d in %s to register this business permit.'):format(fee, moneyType) }
    end

    local business = RSGEcon.SetBusiness(businessId, {
        business_id = businessId,
        citizenid = citizenid,
        region_name = regionName,
        business_name = businessName,
        license_type = licenseType,
        vat_registered = true,
        status = 'active',
        metadata = metadata,
    })

    if not business then
        return { ok = false, code = 'business_register_failed', message = 'Unable to register the business permit right now.' }
    end

    Player.Functions.RemoveMoney(moneyType, fee, ('business permit: %s'):format(businessId))

    local permitMetadata = {
        citizenid = citizenid,
        business_id = business.business_id or businessId,
        business_name = business.business_name or businessName,
        license_type = licenseType,
        market_id = marketId,
        region_name = regionName,
        region_alias = regionName,
        issued_at = os.date('%Y-%m-%d %H:%M:%S'),
        fee_paid = fee,
    }

    if metadata.owner_name then
        permitMetadata.owner_name = metadata.owner_name
    end

    if not ensurePermitItem(src, permitMetadata) then
        Player.Functions.AddMoney(moneyType, fee, ('business permit refund: %s'):format(businessId))
        RSGEcon.DeleteBusiness(businessId, regionName)
        return { ok = false, code = 'permit_item_failed', message = 'Business was registered but the permit item could not be issued.' }
    end

    return {
        ok = true,
        code = 'registered',
        message = ('Registered %s in %s for $%d.'):format(businessName, regionName, fee),
        business = business,
        permit = permitMetadata,
    }
end

local function playerHasBusinessPermit(src, filters)
    filters = filters or {}

    local Player = RSGCore.Functions.GetPlayer(src)
    if not Player then
        return false, { code = 'player_not_found', message = 'Player not found.' }
    end

    filters.citizenid = filters.citizenid or Player.PlayerData.citizenid

    local permit, info = getMatchingBusinessPermit(src, filters)
    if not permit then
        return false, { code = 'missing_permit', message = 'You need the matching business permit to access this stall store.' }
    end

    local businessId = tostring(filters.business_id or info.business_id or '')
    local regionName = filters.region_name or info.region_name or info.region_alias
    local business = businessId ~= '' and RSGEcon.ResolveBusiness(businessId, regionName) or nil

    if not business then
        return false, { code = 'business_not_found', message = 'The linked business registration could not be found.' }
    end

    if normalizeRegion(business.region_name) ~= normalizeRegion(regionName) then
        return false, { code = 'business_region_mismatch', message = 'The business permit region does not match this market stall.' }
    end

    if tostring(business.citizenid or '') ~= tostring(filters.citizenid or '') then
        return false, { code = 'business_owner_mismatch', message = 'This business permit belongs to a different owner.' }
    end

    if tostring(filters.license_type or '') ~= '' and tostring(business.license_type or '') ~= tostring(filters.license_type or '') then
        return false, { code = 'business_type_mismatch', message = 'This permit is not valid for market stall access.' }
    end

    return true, {
        business = business,
        permit = info,
        code = 'ok',
    }
end

RSGCore.Commands.Add('registerbiz', 'Register / update a business in this region', {
    { name = 'region', help = 'region name or "here"' },
    { name = 'licenseType', help = 'type (e.g. shop, market, etc)' },
    { name = 'name', help = 'business name (rest of args)' },
}, true, function(source, args)
    local src = source
    local regionArg = args[1]
    local licenseType = tostring(args[2] or 'general')
    local businessName = #args >= 3 and table.concat(args, ' ', 3) or nil

    if not businessName then
        return RSGEcon.Notify(src, 'Economy', 'Usage: /registerbiz [region|here] [licenseType] [business name]', 'error')
    end

    local player = RSGCore.Functions.GetPlayer(src)
    if not player then
        return
    end

    local regionName = regionArg
    if regionArg == 'here' or not regionArg or regionArg == '' then
        regionName = getHereRegionAlias(src)
        if not regionName then
            return RSGEcon.Notify(src, 'Economy', 'Unable to determine your current region.', 'error')
        end
    end

    if not exports['rsg-economy']:CanActOnRegion(src, regionName, 'command.registerbiz') then
        return RSGEcon.Notify(src, 'Economy', 'You are not allowed to manage businesses for this region.', 'error')
    end

    upsertBusiness(player.PlayerData.citizenid, regionName, businessName, licenseType, true)
    RSGEcon.Notify(src, 'Economy', ('Registered business "%s" in %s.'):format(businessName, normRegion(regionName)), 'success')
end, 'user')

RSGCore.Commands.Add('unregisterbiz', 'Clear your business registration in this region', {
    { name = 'region', help = 'region name or "here"' },
}, false, function(source, args)
    local src = source
    local regionArg = args[1]
    local player = RSGCore.Functions.GetPlayer(src)
    if not player then
        return
    end

    local regionName = regionArg
    if regionArg == 'here' or not regionArg or regionArg == '' then
        regionName = getHereRegionAlias(src)
        if not regionName then
            return RSGEcon.Notify(src, 'Economy', 'Unable to determine your current region.', 'error')
        end
    end

    clearBusiness(player.PlayerData.citizenid, regionName)
    RSGEcon.Notify(src, 'Economy', ('Cleared your business registration in %s.'):format(normRegion(regionName)), 'success')
end, 'user')

RSGCore.Commands.Add('bizinfo', 'Show your business info in this region', {
    { name = 'region', help = 'region name or "here"' },
}, false, function(source, args)
    local src = source
    local regionArg = args[1]
    local player = RSGCore.Functions.GetPlayer(src)
    if not player then
        return
    end

    local regionName = regionArg
    if regionArg == 'here' or not regionArg or regionArg == '' then
        regionName = getHereRegionAlias(src)
        if not regionName then
            return RSGEcon.Notify(src, 'Economy', 'Unable to determine your current region.', 'error')
        end
    end

    local row = getBusinessRow(player.PlayerData.citizenid, regionName)
    if not row then
        return RSGEcon.Notify(src, 'Economy', 'No business registered in this region.', 'inform')
    end

    local account = RSGEcon.GetBusinessAccount(row.id)
    RSGEcon.Notify(src, 'Business Info', ('Name: %s\nType: %s\nVAT: %s\nBalance: $%.2f'):format(
        row.business_name,
        row.license_type,
        row.vat_registered == 1 and 'Registered' or 'No',
        tonumber(account and account.balance or 0) or 0
    ), 'inform', 9000)
end, 'user')

exports('GetBusinessForCitizen', function(citizenid, regionName)
    return getBusinessRow(citizenid, regionName)
end)

exports('IsVATRegistered', function(citizenid, regionName)
    local row = getBusinessRow(citizenid, regionName)
    return row and row.vat_registered == 1 or false
end)

exports('RegisterBusiness', function(data)
    data = data or {}
    if not data.citizenid or not data.region_name then
        return nil
    end

    return RSGEcon.SetBusiness(data.business_id or data.citizenid, data)
end)

exports('RegisterBusinessPermit', registerBusinessPermit)
exports('PlayerHasBusinessPermit', playerHasBusinessPermit)
