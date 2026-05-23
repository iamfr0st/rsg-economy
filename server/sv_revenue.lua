exports('RecordCollectedTax', function(regionName, taxCategory, taxAmountDollars, subtotalDollars, buyerIdentifier, sellerCitizenId, description)
    local region = RSGEcon.NormalizeName(regionName)
    local tax = tonumber(taxAmountDollars or 0) or 0
    local subtotal = tonumber(subtotalDollars or 0) or 0

    RSGEcon.RegisterTransaction({
        region_name = region,
        transaction_type = 'tax_collection',
        tax_category = taxCategory,
        direction = 'credit',
        gross = subtotal,
        tax = tax,
        net = tax,
        reference = description,
        actor_citizenid = buyerIdentifier,
        counterparty_citizenid = sellerCitizenId,
        metadata = {
            buyer_identifier = buyerIdentifier,
            seller_citizenid = sellerCitizenId,
        },
    })

    RSGEcon.AdjustRegionAccount(region, 'revenue', tax)
    return true
end)

exports('GetRegionBalance', function(regionName)
    return RSGEcon.GetRegionAccountBalance(regionName, 'revenue')
end)

exports('TransferRevenueToTreasury', function(regionName)
    local balance = tonumber(RSGEcon.GetRegionAccountBalance(regionName, 'revenue') or 0) or 0
    local amount = math.floor(balance + 0.5)
    if amount <= 0 then
        return 0
    end

    RSGEcon.AdjustRegionAccount(regionName, 'revenue', -amount)
    RSGEcon.AdjustRegionAccount(regionName, 'treasury', amount)
    RSGEcon.RegisterTransaction({
        region_name = regionName,
        transaction_type = 'revenue_to_treasury',
        tax_category = 'treasury',
        direction = 'transfer',
        gross = amount,
        tax = 0,
        net = amount,
        reference = 'Revenue transferred into treasury',
    })

    return amount
end)
