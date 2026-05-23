local RSGCore = exports['rsg-core']:GetCoreObject()

RSGEcon = RSGEcon or {}

local function encodeJson(data)
    if data == nil then
        return nil
    end

    local ok, encoded = pcall(json.encode, data)
    if ok then
        return encoded
    end

    return nil
end

function RSGEcon.Notify(src, title, description, type_, duration)
    if not src or src <= 0 then
        return
    end

    TriggerClientEvent('ox_lib:notify', src, {
        title = title or 'Economy',
        description = description or '',
        type = type_ or 'inform',
        duration = duration or 6000,
    })
end

function RSGEcon.GetPlayer(src)
    return RSGCore.Functions.GetPlayer(src)
end

function RSGEcon.GetCitizenId(src)
    local player = RSGEcon.GetPlayer(src)
    return player and player.PlayerData and player.PlayerData.citizenid or nil
end

function RSGEcon.GetRegionFromCoords(coords)
    coords = RSGEcon.NormalizeCoords(coords)
    if not coords then
        return nil
    end

    local resolved
    local ok = pcall(function()
        resolved = exports['rsg-economy']:resolve(coords)
    end)

    if ok and type(resolved) == 'table' then
        local alias = RSGEcon.NormalizeName(resolved.state_name or resolved.name)
        return {
            alias = alias,
            region_name = alias,
            state_name = resolved.state_name or resolved.name,
            state_hash = resolved.state_hash,
            scope = resolved.scope,
            source = 'coords',
            raw = resolved,
        }
    end

    local state
    ok = pcall(function()
        state = exports['rsg-economy']:getState(coords)
    end)
    if not ok or type(state) ~= 'table' then
        return nil
    end

    local alias = RSGEcon.NormalizeName(state.name)
    return {
        alias = alias,
        region_name = alias,
        state_name = state.name,
        state_hash = state.hash,
        scope = 'state',
        source = state.source or 'coords',
        raw = state,
    }
end

function RSGEcon.GetPlayerRegion(src)
    local ok, stateHash, alias, displayName = pcall(function()
        return lib.callback.await('rsg-economy:getRegionContext', src)
    end)

    if ok and alias then
        alias = RSGEcon.NormalizeName(alias)
        return {
            alias = alias,
            region_name = alias,
            state_hash = stateHash,
            state_name = displayName or alias,
            source = 'client_callback',
        }
    end

    local ped = GetPlayerPed(src)
    if ped and ped ~= 0 then
        local coords = GetEntityCoords(ped)
        local fallback = RSGEcon.GetRegionFromCoords(coords)
        if fallback and fallback.alias then
            fallback.source = fallback.source or 'server_coords'
            return fallback
        end
    end

    return nil
end

function RSGEcon.GetTaxRate(regionName, category)
    regionName = RSGEcon.NormalizeName(regionName)
    category = RSGEcon.NormalizeCategory(category)
    if regionName == '' or category == '' then
        return 0
    end

    local row = MySQL.single.await([[
        SELECT rate_basis_points, enabled
        FROM economy_tax_rates
        WHERE region_name = ? AND tax_category = ?
        LIMIT 1
    ]], { regionName, category })

    local enabled = row and row.enabled
    local isEnabled = enabled == true or tonumber(enabled or 0) == 1
    if not row or not isEnabled then
        return 0
    end

    return (tonumber(row.rate_basis_points or 0) or 0) / 100.0
end

function RSGEcon.GetTaxProfile(regionName)
    regionName = RSGEcon.NormalizeName(regionName)
    local rows = MySQL.query.await([[
        SELECT tax_category, rate_basis_points, enabled
        FROM economy_tax_rates
        WHERE region_name = ?
    ]], { regionName }) or {}

    local profile = {}
    for category in pairs(RSGEcon.DefaultCategories) do
        profile[category] = 0
    end

    for _, row in ipairs(rows) do
        local category = RSGEcon.NormalizeCategory(row.tax_category)
        local enabled = row.enabled
        local isEnabled = enabled == true or tonumber(enabled or 0) == 1
        if isEnabled then
            profile[category] = (tonumber(row.rate_basis_points or 0) or 0) / 100.0
        end
    end

    return profile
end

function RSGEcon.SetTaxRate(regionName, category, percent)
    regionName = RSGEcon.NormalizeName(regionName)
    category = RSGEcon.NormalizeCategory(category)
    percent = tonumber(percent or 0) or 0
    if regionName == '' or category == '' then
        return false
    end

    MySQL.insert.await([[
        INSERT INTO economy_tax_rates (region_name, tax_category, rate_basis_points, enabled)
        VALUES (?, ?, ?, 1)
        ON DUPLICATE KEY UPDATE
            rate_basis_points = VALUES(rate_basis_points),
            enabled = 1
    ]], { regionName, category, math.floor(percent * 100 + 0.5) })

    return true
end

function RSGEcon.ClearTaxRate(regionName, category)
    regionName = RSGEcon.NormalizeName(regionName)
    category = tostring(category or 'all'):lower()
    if category == 'all' then
        MySQL.query.await('DELETE FROM economy_tax_rates WHERE region_name = ?', { regionName })
        return true
    end

    MySQL.query.await('DELETE FROM economy_tax_rates WHERE region_name = ? AND tax_category = ?', {
        regionName,
        RSGEcon.NormalizeCategory(category),
    })
    return true
end

local function getResidencyRegionForCitizen(citizenid)
    if not citizenid or citizenid == '' then
        return nil
    end

    local row = MySQL.single.await('SELECT * FROM rsg_residency WHERE citizenid = ? ORDER BY id DESC LIMIT 1', { citizenid })
    if not row then
        return nil
    end

    local region = row.region_alias or row.region_name or row.region or row.state or row.zone or row.region_hash
    return region and RSGEcon.NormalizeName(region) or nil
end

local function playerHasResidencyDocument(player)
    local docName = Config and Config.ResidencyTax and Config.ResidencyTax.DocItem or 'residency_document'
    for _, item in pairs(player.PlayerData.items or {}) do
        if item and item.name == docName and (tonumber(item.amount or 0) or 0) > 0 then
            return true
        end
    end

    return false
end

function RSGEcon.GetResidencyFactor(src, regionName, category)
    if not Config or not Config.ResidencyTax or not Config.ResidencyTax.Enabled then
        return 1.0, false
    end

    category = RSGEcon.NormalizeCategory(category)
    if Config.ResidencyTax.Categories and Config.ResidencyTax.Categories[category] == false then
        return 1.0, false
    end

    local player = RSGEcon.GetPlayer(src)
    if not player then
        return 1.0, false
    end

    local citizenid = player.PlayerData.citizenid
    local isResident = playerHasResidencyDocument(player) and getResidencyRegionForCitizen(citizenid) == RSGEcon.NormalizeName(regionName)
    local residentPct = tonumber(Config.ResidencyTax.ResidentPercent or 50) or 50
    local nonResidentPct = tonumber(Config.ResidencyTax.NonResidentPercent or 100) or 100
    local factor = (isResident and residentPct or nonResidentPct) / 100.0

    return factor, isResident
end

function RSGEcon.CalculateTax(regionName, amount, category, options)
    options = options or {}
    regionName = RSGEcon.NormalizeName(regionName)
    category = RSGEcon.NormalizeCategory(category)

    local gross = RSGEcon.Round2(amount)
    local basePercent = RSGEcon.GetTaxRate(regionName, category)
    local residencyFactor, isResident = 1.0, false
    if options.source then
        residencyFactor, isResident = RSGEcon.GetResidencyFactor(options.source, regionName, category)
    end

    local appliedPercent = basePercent * residencyFactor
    local taxAmount = RSGEcon.Round2(gross * (appliedPercent / 100.0))
    local mode = category == 'trade' and 'deduct' or 'add'

    if Config and Config.Debug then
        local actor = tonumber(options.source or 0) or 0
        print(('[rsg-economy] tax calc actor=%s region=%s category=%s gross=%.2f base_pct=%.2f residency_factor=%.2f is_resident=%s applied_pct=%.2f tax=%.2f payout=%.2f mode=%s')
            :format(
                actor > 0 and actor or 'n/a',
                regionName ~= '' and regionName or 'unknown',
                category,
                gross,
                basePercent,
                residencyFactor,
                tostring(isResident),
                appliedPercent,
                taxAmount,
                mode == 'deduct' and RSGEcon.Round2(gross - taxAmount) or RSGEcon.Round2(gross + taxAmount),
                mode
            ))
    end

    return {
        region_name = regionName ~= '' and regionName or 'unknown',
        category = category,
        gross = gross,
        subtotal = gross,
        tax = taxAmount,
        total = mode == 'add' and RSGEcon.Round2(gross + taxAmount) or gross,
        net = mode == 'deduct' and RSGEcon.Round2(gross - taxAmount) or gross,
        percent = appliedPercent,
        base_percent = basePercent,
        residency_factor = residencyFactor,
        residency_applied = isResident,
        mode = mode,
    }
end

function RSGEcon.ResolveBusiness(identifier, regionName)
    regionName = regionName and RSGEcon.NormalizeName(regionName) or nil

    local query, params
    if type(identifier) == 'number' then
        query = 'SELECT * FROM economy_businesses WHERE id = ? LIMIT 1'
        params = { identifier }
    else
        local idText = tostring(identifier or '')
        if idText:sub(1, 4) == 'biz_' then
            query = 'SELECT * FROM economy_businesses WHERE business_id = ? LIMIT 1'
            params = { idText }
        elseif regionName and idText ~= '' then
            query = 'SELECT * FROM economy_businesses WHERE citizenid = ? AND region_name = ? LIMIT 1'
            params = { idText, regionName }
        else
            return nil
        end
    end

    local business = MySQL.single.await(query, params)
    if not business then
        return nil
    end

    business.region_name = RSGEcon.NormalizeName(business.region_name)
    business.business_name = business.business_name or business.name
    return business
end

function RSGEcon.EnsureBusinessAccount(businessPk)
    local businessId = tonumber(businessPk or 0) or 0
    if businessId <= 0 then
        return nil
    end

    MySQL.insert.await([[
        INSERT INTO economy_business_accounts (business_id, balance_cents)
        VALUES (?, 0)
        ON DUPLICATE KEY UPDATE business_id = VALUES(business_id)
    ]], { businessId })

    return MySQL.single.await('SELECT * FROM economy_business_accounts WHERE business_id = ? LIMIT 1', { businessId })
end

function RSGEcon.GetBusinessAccount(identifier, regionName)
    local business = RSGEcon.ResolveBusiness(identifier, regionName)
    if not business then
        return nil
    end

    local account = RSGEcon.EnsureBusinessAccount(business.id)
    return {
        business_id = business.business_id or ('biz_' .. business.id),
        business_pk = business.id,
        business_name = business.business_name,
        owner_citizenid = business.citizenid,
        region_name = business.region_name,
        balance = RSGEcon.FromCents(account and account.balance_cents or 0),
        balance_cents = tonumber(account and account.balance_cents or 0) or 0,
        status = business.status,
        vat_registered = tonumber(business.vat_registered or 0) == 1,
    }
end

function RSGEcon.SetBusiness(identifier, data)
    data = data or {}
    local regionName = RSGEcon.NormalizeName(data.region_name)
    local citizenid = data.citizenid
    local businessName = tostring(data.business_name or 'Business')
    local licenseType = tostring(data.license_type or 'general')
    local vatRegistered = data.vat_registered == nil and 1 or (data.vat_registered and 1 or 0)
    local business = RSGEcon.ResolveBusiness(identifier, regionName)

    if business then
        MySQL.update.await([[
            UPDATE economy_businesses
            SET business_name = ?, license_type = ?, vat_registered = ?, status = ?, metadata_json = ?
            WHERE id = ?
        ]], {
            businessName,
            licenseType,
            vatRegistered,
            tostring(data.status or business.status or 'active'),
            encodeJson(data.metadata),
            business.id,
        })
    else
        MySQL.insert.await([[
            INSERT INTO economy_businesses (business_id, citizenid, region_name, business_name, license_type, vat_registered, status, metadata_json)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ]], {
            data.business_id,
            citizenid,
            regionName,
            businessName,
            licenseType,
            vatRegistered,
            tostring(data.status or 'active'),
            encodeJson(data.metadata),
        })
    end

    business = RSGEcon.ResolveBusiness(data.business_id or citizenid, regionName)
    if business then
        RSGEcon.EnsureBusinessAccount(business.id)
    end

    return business
end

function RSGEcon.DeleteBusiness(identifier, regionName)
    local business = RSGEcon.ResolveBusiness(identifier, regionName)
    if not business then
        return false
    end

    MySQL.query.await('DELETE FROM economy_business_accounts WHERE business_id = ?', { business.id })
    MySQL.query.await('DELETE FROM economy_businesses WHERE id = ?', { business.id })
    return true
end

function RSGEcon.AdjustBusinessBalance(identifier, regionName, delta, reason, metadata)
    local business = RSGEcon.ResolveBusiness(identifier, regionName)
    if not business then
        return false, 'business_not_found'
    end

    local account = RSGEcon.EnsureBusinessAccount(business.id)
    local deltaCents = RSGEcon.ToCents(delta)
    local current = tonumber(account and account.balance_cents or 0) or 0
    if deltaCents < 0 and current < math.abs(deltaCents) then
        return false, 'insufficient_funds'
    end

    MySQL.update.await('UPDATE economy_business_accounts SET balance_cents = balance_cents + ? WHERE business_id = ?', {
        deltaCents,
        business.id,
    })

    local updated = RSGEcon.GetBusinessAccount(business.id)
    RSGEcon.RegisterTransaction({
        business_id = business.id,
        region_name = business.region_name,
        transaction_type = deltaCents >= 0 and 'business_income' or 'business_expense',
        tax_category = 'business',
        direction = deltaCents >= 0 and 'credit' or 'debit',
        gross = math.abs(delta),
        tax = 0,
        net = math.abs(delta),
        reference = reason,
        metadata = metadata,
        counterparty_citizenid = business.citizenid,
    })

    return true, updated
end

function RSGEcon.GetRegionAccountBalance(regionName, accountType)
    local row = MySQL.single.await([[
        SELECT balance_cents
        FROM economy_region_accounts
        WHERE region_name = ? AND account_type = ?
        LIMIT 1
    ]], { RSGEcon.NormalizeName(regionName), tostring(accountType or 'revenue') })

    return RSGEcon.FromCents(row and row.balance_cents or 0)
end

function RSGEcon.AdjustRegionAccount(regionName, accountType, amount)
    local normalized = RSGEcon.NormalizeName(regionName)
    MySQL.insert.await([[
        INSERT INTO economy_region_accounts (region_name, account_type, balance_cents)
        VALUES (?, ?, ?)
        ON DUPLICATE KEY UPDATE balance_cents = balance_cents + VALUES(balance_cents)
    ]], { normalized, tostring(accountType or 'revenue'), RSGEcon.ToCents(amount) })

    return RSGEcon.GetRegionAccountBalance(normalized, accountType)
end

function RSGEcon.RegisterTransaction(data)
    data = data or {}
    local regionName = RSGEcon.NormalizeName(data.region_name)
    local gross = tonumber(data.gross or data.subtotal or 0) or 0
    local tax = tonumber(data.tax or 0) or 0
    local net = tonumber(data.net or gross) or 0

    return MySQL.insert.await([[
        INSERT INTO economy_transactions (
            business_id, region_name, transaction_type, tax_category, direction,
            gross_cents, tax_cents, net_cents, reference, metadata_json,
            actor_source, actor_citizenid, counterparty_citizenid
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ]], {
        data.business_id,
        regionName ~= '' and regionName or 'unknown',
        tostring(data.transaction_type or 'transaction'),
        RSGEcon.NormalizeCategory(data.tax_category or data.category or 'sales'),
        tostring(data.direction or 'credit'),
        RSGEcon.ToCents(gross),
        RSGEcon.ToCents(tax),
        RSGEcon.ToCents(net),
        data.reference,
        encodeJson(data.metadata),
        tonumber(data.actor_source or 0) or nil,
        data.actor_citizenid,
        data.counterparty_citizenid,
    })
end

-- Shared region resolver for business resources that already know a location.
exports('GetRegionFromCoords', function(coords)
    return RSGEcon.GetRegionFromCoords(coords)
end)

-- Server-authoritative player region context for integrations that only have a source id.
exports('GetPlayerRegion', function(src)
    return RSGEcon.GetPlayerRegion(src)
end)

-- Central tax source of truth. Call this instead of embedding rates in dependent resources.
exports('CalculateTax', function(regionName, amount, category, options)
    return RSGEcon.CalculateTax(regionName, amount, category, options)
end)

-- Generic transaction writer for business resources that need audit trail entries.
exports('RegisterTransaction', function(data)
    return RSGEcon.RegisterTransaction(data)
end)

-- Returns business metadata plus current account balance.
exports('GetBusinessAccount', function(identifier, regionName)
    return RSGEcon.GetBusinessAccount(identifier, regionName)
end)

-- Credits a business account and records an audit entry.
exports('AddBusinessIncome', function(identifier, amount, reason, metadata)
    return RSGEcon.AdjustBusinessBalance(identifier, nil, amount, reason, metadata)
end)

-- Debits a business account and records an audit entry.
exports('RemoveBusinessFunds', function(identifier, amount, reason, metadata)
    return RSGEcon.AdjustBusinessBalance(identifier, nil, -math.abs(tonumber(amount or 0) or 0), reason, metadata)
end)
