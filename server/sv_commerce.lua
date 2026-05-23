local function round2(value)
    return RSGEcon.Round2(tonumber(value or 0) or 0)
end

local function getPlayerIdentifierSafe(src)
    if not src or src <= 0 or not GetPlayerIdentifier then
        return nil
    end

    local ok, identifier = pcall(function()
        return GetPlayerIdentifier(src, 0)
    end)

    if ok then
        return identifier
    end

    return nil
end

local function resolveRegionContext(data)
    data = data or {}

    if data.region_name or data.regionName then
        local normalized = RSGEcon.NormalizeName(data.region_name or data.regionName)
        return {
            alias = normalized ~= '' and normalized or 'unknown',
            region_name = normalized ~= '' and normalized or 'unknown',
            source = 'explicit',
        }
    end

    local coords = data.coords or data.location or data.position
    if coords then
        local region = RSGEcon.GetRegionFromCoords(coords)
        if region and region.alias then
            region.source = region.source or 'coords'
            return region
        end
    end

    local src = tonumber(data.source or data.src or 0) or 0
    if src > 0 then
        local region = RSGEcon.GetPlayerRegion(src)
        if region and region.alias then
            region.source = region.source or 'player'
            return region
        end
    end

    return {
        alias = 'unknown',
        region_name = 'unknown',
        source = 'fallback',
    }
end

local function buildTransactionQuote(data)
    data = data or {}

    local src = tonumber(data.source or data.src or 0) or 0
    local quantity = tonumber(data.quantity or data.amount or 1) or 0
    local unitPrice = tonumber(data.unit_price or data.unitPrice or data.basePrice or data.price or 0) or 0
    local category = RSGEcon.NormalizeCategory(data.category or 'sales')

    quantity = quantity < 0 and 0 or quantity
    unitPrice = round2(unitPrice)

    local regionContext = resolveRegionContext(data)
    local calc = RSGEcon.CalculateTax(regionContext.alias or 'unknown', unitPrice * quantity, category, {
        source = src > 0 and src or nil,
    })

    return {
        category = category,
        quantity = quantity,
        unit_price = unitPrice,
        region_name = calc.region_name or regionContext.alias or 'unknown',
        region_context = regionContext,
        gross = round2(calc.gross or (unitPrice * quantity)),
        subtotal = round2(calc.subtotal or (unitPrice * quantity)),
        tax = round2(calc.tax or 0),
        total = round2(calc.total or (unitPrice * quantity)),
        net = round2(calc.net or (unitPrice * quantity)),
        percent = tonumber(calc.percent or 0) or 0,
        base_percent = tonumber(calc.base_percent or 0) or 0,
        residency_factor = tonumber(calc.residency_factor or 1.0) or 1.0,
        residency_applied = calc.residency_applied == true,
        mode = calc.mode or (category == 'trade' and 'deduct' or 'add'),
        actor_total = calc.mode == 'deduct' and round2(calc.net or 0) or round2(calc.total or 0),
        counterparty_total = calc.mode == 'deduct' and round2(calc.gross or 0) or round2(calc.total or 0),
    }
end

local function finalizeTransaction(data)
    data = data or {}

    local src = tonumber(data.source or data.src or 0) or 0
    local quote = type(data.quote) == 'table' and data.quote or buildTransactionQuote(data)
    local reference = data.reference or data.description or ('transaction: ' .. tostring(quote.category or data.category or 'sales'))
    local actorCitizenId = data.actor_citizenid or (src > 0 and RSGEcon.GetCitizenId(src) or nil)
    local sellerCitizenId = data.seller_citizenid
    local buyerIdentifier = data.buyer_identifier or getPlayerIdentifierSafe(src)
    local direction = tostring(data.direction or (quote.mode == 'deduct' and 'credit' or 'debit'))
    local ledgerNet = tonumber(data.net_amount)

    if ledgerNet == nil then
        if quote.mode == 'deduct' then
            ledgerNet = quote.actor_total or quote.net
        else
            ledgerNet = quote.actor_total or quote.total
        end
    end

    if tonumber(quote.tax or 0) and tonumber(quote.tax or 0) > 0 then
        exports['rsg-economy']:RecordCollectedTax(
            quote.region_name,
            quote.category,
            quote.tax,
            quote.gross,
            buyerIdentifier,
            sellerCitizenId,
            reference
        )
    end

    local metadata = data.metadata or {}
    metadata.unit_price = quote.unit_price
    metadata.quantity = quote.quantity
    metadata.tax_mode = quote.mode
    metadata.tax_percent = quote.percent
    metadata.region_source = quote.region_context and quote.region_context.source or nil

    return exports['rsg-economy']:RegisterTransaction({
        business_id = data.business_id,
        region_name = quote.region_name,
        transaction_type = data.transaction_type or 'business_transaction',
        tax_category = quote.category,
        direction = direction,
        gross = quote.gross,
        tax = quote.tax,
        net = round2(ledgerNet),
        reference = reference,
        metadata = metadata,
        actor_source = src > 0 and src or nil,
        actor_citizenid = actorCitizenId,
        counterparty_citizenid = data.counterparty_citizenid,
    })
end

function GetTransactionQuote(data)
    return buildTransactionQuote(data)
end

function FinalizeTransaction(data)
    return finalizeTransaction(data)
end

exports('GetTransactionQuote', buildTransactionQuote)
exports('FinalizeTransaction', finalizeTransaction)
