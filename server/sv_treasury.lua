local RSGCore = exports['rsg-core']:GetCoreObject()
local GOV_TABLE = Config.TableName or 'governors'

local ALIAS_TO_HASH, HASH_TO_NAME = {}, {}

local function titlecase(s)
    return (s:gsub('(%a)([%w_]*)', function(a, b)
        return a:upper() .. b:lower()
    end))
end

local function prettyFromStateKey(k)
    return titlecase(k:gsub('^STATE_', ''):gsub('_', ' '))
end

local function toHexHash(hash)
    if type(hash) == 'number' then
        return string.format('0x%08X', hash)
    end
    if type(hash) == 'string' then
        return hash
    end
    return nil
end

local function buildRegionMapsFromConfig()
    ALIAS_TO_HASH, HASH_TO_NAME = {}, {}
    if not Config or type(Config.StateDistricts) ~= 'table' then
        print('[rsg-economy] [treasury] Config.StateDistricts missing; region aliases unavailable.')
        return
    end

    for stateKey in pairs(Config.StateDistricts) do
        local k = stateKey:upper()
        if not k:find('^STATE_') then
            k = 'STATE_' .. k
        end

        local numericHash = GetHashKey(k)
        if numericHash ~= 0 then
            local name = prettyFromStateKey(k)
            local hexHash = toHexHash(numericHash)
            HASH_TO_NAME[hexHash] = name
            ALIAS_TO_HASH[name:lower()] = hexHash
            ALIAS_TO_HASH[name:gsub('%s+', '_'):lower()] = hexHash
            ALIAS_TO_HASH[k:lower()] = hexHash
        end
    end
end

CreateThread(buildRegionMapsFromConfig)

local function notify(src, message, msgType)
    RSGEcon.Notify(src, 'Governor', message, msgType or 'inform', 6000)
end

local function normalizeRegion(arg)
    if not arg then
        return nil
    end

    local s = tostring(arg):gsub('^%s+', ''):gsub('%s+$', '')
    if s == '' then
        return nil
    end

    local lower = s:lower()
    if lower:find('^0x') then
        return lower
    end

    local dec = tonumber(s)
    if dec then
        return toHexHash(dec)
    end

    if ALIAS_TO_HASH[lower] then
        return ALIAS_TO_HASH[lower]
    end

    local key = lower:gsub('%s+', '_')
    if not key:find('^state_') then
        key = 'state_' .. key
    end

    local h = GetHashKey(key:upper())
    if h ~= 0 then
        return toHexHash(h)
    end

    return nil
end

local function regionNameFromHash(regionHash)
    local hex = normalizeRegion(regionHash)
    return HASH_TO_NAME[hex] or tostring(hex or regionHash or 'unknown')
end

local function isOwner(src)
    if Config and Config.AcePermission and IsPlayerAceAllowed(src, Config.AcePermission) then
        return true
    end

    local ids = GetPlayerIdentifiers(src)
    local allow = {}
    for _, id in ipairs(Config.OwnerIdentifiers or {}) do
        allow[string.lower(id)] = true
    end

    for _, pid in ipairs(ids) do
        if allow[string.lower(pid)] then
            return true
        end
    end

    return false
end

local function getLicenseIdentifier(src)
    return string.lower(RSGCore.Functions.GetIdentifier(src, 'license') or '')
end

local function isGovernorOf(src, regionHash, cb)
    local regHex = normalizeRegion(regionHash)
    if not regHex then
        return cb(false)
    end

    MySQL.Async.fetchScalar(
        ('SELECT identifier FROM `%s` WHERE region_hash = ? LIMIT 1'):format(GOV_TABLE),
        { regHex },
        function(identifier)
            if not identifier then return cb(false) end
            local myLic = getLicenseIdentifier(src)
            cb(myLic ~= '' and myLic == string.lower(identifier))
        end
    )
end

local function getBalance(regionHash, cb)
    local regHex = normalizeRegion(regionHash)
    if not regHex then
        return cb(0)
    end

    local regionName = RSGEcon.NormalizeName(regionNameFromHash(regHex))
    cb(math.floor(tonumber(RSGEcon.GetRegionAccountBalance(regionName, 'treasury') or 0) or 0))
end

exports('RecordTax', function(regionHash, amount, sellerCitizenId, context, baseRevenue)
    local regHex = normalizeRegion(regionHash)
    local amt = tonumber(amount or 0) or 0
    if not regHex or amt <= 0 then
        return false
    end

    local regionName = RSGEcon.NormalizeName(regionNameFromHash(regHex))
    RSGEcon.AdjustRegionAccount(regionName, 'treasury', amt)
    RSGEcon.RegisterTransaction({
        region_name = regionName,
        transaction_type = context or 'treasury_credit',
        tax_category = 'treasury',
        direction = 'credit',
        gross = amt,
        tax = 0,
        net = amt,
        reference = context,
        counterparty_citizenid = sellerCitizenId,
        metadata = { base_revenue = baseRevenue, region_hash = regHex },
    })
    return true
end)

exports('CreditRegionTreasury', function(regionArg, amount, context, actorSource, metadata)
    local regHex = normalizeRegion(regionArg)
    local amt = tonumber(amount or 0) or 0
    if not regHex or amt <= 0 then
        return false, 'invalid_region_or_amount'
    end

    local regionName = RSGEcon.NormalizeName(regionNameFromHash(regHex))
    if not regionName or regionName == '' or regionName == 'unknown' then
        return false, 'invalid_region_name'
    end

    local ok, err = pcall(function()
        RSGEcon.AdjustRegionAccount(regionName, 'treasury', amt)
        RSGEcon.RegisterTransaction({
            region_name = regionName,
            transaction_type = context or 'treasury_credit',
            tax_category = 'treasury',
            direction = 'credit',
            gross = amt,
            tax = 0,
            net = amt,
            reference = context or 'Treasury credit',
            actor_source = tonumber(actorSource or 0) or nil,
            actor_citizenid = actorSource and RSGEcon.GetCitizenId(actorSource) or nil,
            metadata = metadata,
        })
    end)

    if not ok then
        return false, tostring(err)
    end

    return true, regionName, regHex
end)

exports('GetTreasuryBalance', function(regionHash, cb)
    getBalance(regionHash, cb)
end)

exports('WithdrawFromTreasury', function(regionHash, amount, src, cb)
    local regHex = normalizeRegion(regionHash)
    local amt = math.floor(tonumber(amount or 0) or 0)
    if not regHex or amt <= 0 then
        return cb(false, nil)
    end

    local function doWithdraw()
        getBalance(regHex, function(bal)
            if bal < amt then
                return cb(false, bal)
            end

            local regionName = RSGEcon.NormalizeName(regionNameFromHash(regHex))
            RSGEcon.AdjustRegionAccount(regionName, 'treasury', -amt)
            RSGEcon.RegisterTransaction({
                region_name = regionName,
                transaction_type = 'treasury_withdrawal',
                tax_category = 'treasury',
                direction = 'debit',
                gross = amt,
                tax = 0,
                net = amt,
                actor_source = src,
                actor_citizenid = RSGEcon.GetCitizenId(src),
                reference = 'Treasury withdrawal',
                metadata = { region_hash = regHex },
            })

            getBalance(regHex, function(newBal)
                cb(true, newBal)
            end)
        end)
    end

    if isOwner(src) then
        return doWithdraw()
    end

    isGovernorOf(src, regHex, function(ok)
        if not ok then
            return cb(false, nil)
        end
        doWithdraw()
    end)
end)

exports('ResolveRegionHash', function(regionArg)
    return normalizeRegion(regionArg)
end)

RegisterNetEvent('rsg-economy:recordTax', function(regionHash, amount, sellerCitizenId, context, baseRevenue)
    exports['rsg-economy']:RecordTax(regionHash, amount, sellerCitizenId, context, baseRevenue)
end)

RegisterCommand('treasury', function(src, args)
    local regHex = normalizeRegion(args[1])
    if not regHex then
        return notify(src, 'Invalid region. Try /treasury new_hanover', 'error')
    end

    getBalance(regHex, function(bal)
        notify(src, ('Treasury for %s: $%d'):format(regionNameFromHash(regHex), bal), 'inform')
    end)
end, false)

RegisterCommand('withdraw', function(src, args)
    local regHex = normalizeRegion(args[1])
    local amt = tonumber(args[2] or 0) or 0
    if amt <= 0 then
        return notify(src, 'Amount must be > 0', 'error')
    end
    if not regHex then
        return notify(src, 'Invalid region.', 'error')
    end

    exports['rsg-economy']:WithdrawFromTreasury(regHex, amt, src, function(ok, newBal)
        if not ok then
            if newBal then
                notify(src, ('Insufficient funds. Current balance: $%d'):format(newBal), 'error')
            else
                notify(src, 'Only the governor of this region or an admin can withdraw.', 'error')
            end
            return
        end

        notify(src, ('Withdrew $%d from %s. New balance: $%d'):format(amt, regionNameFromHash(regHex), newBal or 0), 'success')
    end)
end, false)
