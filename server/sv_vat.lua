-- sv_vat.lua

--========================================================--
-- rsg-economy / server/sv_vat.lua
-- Hybrid VAT v2.0 (Full Ledger Mode)
--========================================================--

local RSGCore = exports['rsg-core']:GetCoreObject()

------------------------------------------------------------
-- Region VAT enable check
------------------------------------------------------------
local function isRegionVATEnabled(region_name)
    if not Config or not Config.VAT then return false end
    if Config.VAT.EnabledGlobal then return true end
    region_name = string.lower(region_name or "unknown")
    if type(Config.VAT.RegionsEnabled) == "table" then
        return Config.VAT.RegionsEnabled[region_name] == true
    end
    return false
end

------------------------------------------------------------
-- SQL Helpers: ensure business + vat accounts
------------------------------------------------------------
local function ensureBusinessRow(citizenid, region_name)
    region_name = string.lower(region_name)
    local existing = RSGEcon.ResolveBusiness(citizenid, region_name)
    if existing and existing.id then
        return existing.id
    end

    local created = RSGEcon.SetBusiness(citizenid, {
        business_id = ('biz_%s_%s'):format(region_name, citizenid),
        citizenid = citizenid,
        region_name = region_name,
        business_name = ('Business %s'):format(citizenid),
        vat_registered = true,
    })

    return created and created.id or nil
end

local function ensureVATAccount(business_id, region_name)
    region_name = string.lower(region_name)
    local acc = MySQL.single.await(
        "SELECT * FROM economy_vat_accounts WHERE business_id = ? AND region_name = ? LIMIT 1",
        { business_id, region_name }
    )
    if acc then return acc end

    MySQL.insert.await(
        "INSERT INTO economy_vat_accounts (business_id, region_name, vat_input_cents, vat_output_cents, vat_settled_cents) VALUES (?, ?, 0, 0, 0)",
        { business_id, region_name }
    )

    return {
        business_id = business_id,
        region_name = region_name,
        vat_input_cents = 0,
        vat_output_cents = 0,
        vat_settled_cents = 0,
    }
end

------------------------------------------------------------
-- VAT PUBLIC API
------------------------------------------------------------
local function VAT_RecordOutput(citizenid, region_name, base_amount, tax_amount, tax_rate, ref)
    region_name = string.lower(region_name)
    local bid = ensureBusinessRow(citizenid, region_name)
    if not bid then return false end

    MySQL.insert.await(
        "INSERT INTO economy_vat_ledger (business_id, region_name, direction, base_amount, tax_amount, tax_rate, ref_text) VALUES (?, ?, 'OUTPUT', ?, ?, ?, ?)",
        { bid, region_name, base_amount, tax_amount, tax_rate, ref or "sale" }
    )

    MySQL.update.await(
        "UPDATE economy_vat_accounts SET vat_output_cents = vat_output_cents + ? WHERE business_id = ? AND region_name = ?",
        { math.floor((tax_amount or 0) * 100 + 0.5), bid, region_name }
    )

    return true
end
exports("VAT_RecordOutput", VAT_RecordOutput)

local function VAT_RecordInput(citizenid, region_name, base_amount, tax_amount, tax_rate, ref)
    region_name = string.lower(region_name)
    local bid = ensureBusinessRow(citizenid, region_name)
    if not bid then return false end

    MySQL.insert.await(
        "INSERT INTO economy_vat_ledger (business_id, region_name, direction, base_amount, tax_amount, tax_rate, ref_text) VALUES (?, ?, 'INPUT', ?, ?, ?, ?)",
        { bid, region_name, base_amount, tax_amount, tax_rate, ref or "expense" }
    )

    MySQL.update.await(
        "UPDATE economy_vat_accounts SET vat_input_cents = vat_input_cents + ? WHERE business_id = ? AND region_name = ?",
        { math.floor((tax_amount or 0) * 100 + 0.5), bid, region_name }
    )

    return true
end
exports("VAT_RecordInput", VAT_RecordInput)

local function VAT_GetSummary(citizenid, region_name)
    region_name = string.lower(region_name)
    local rowBiz = MySQL.single.await(
        "SELECT id FROM economy_businesses WHERE citizenid = ? AND region_name = ? LIMIT 1",
        { citizenid, region_name }
    )
    if not rowBiz or not rowBiz.id then
        return { output = 0, input = 0, settled = 0, net_due = 0 }
    end

    local acc = ensureVATAccount(rowBiz.id, region_name)

    local output  = tonumber(acc.vat_output_cents or 0) / 100
    local input   = tonumber(acc.vat_input_cents or 0) / 100
    local settled = tonumber(acc.vat_settled_cents or 0) / 100
    local net_due = output - input - settled

    return {
        output = output,
        input = input,
        settled = settled,
        net_due = net_due
    }
end
exports("VAT_GetSummary", VAT_GetSummary)

local function VAT_Settle(citizenid, region_name, ref)
    region_name = string.lower(region_name)
    local s = VAT_GetSummary(citizenid, region_name)
    local due = s.net_due
    if due == 0 then return 0 end

    local bid = ensureBusinessRow(citizenid, region_name)
    local due_cents = math.floor(due * 100 + 0.5)

    MySQL.insert.await(
        "INSERT INTO economy_vat_ledger (business_id, region_name, direction, base_amount, tax_amount, tax_rate, ref_text) VALUES (?, ?, 'SETTLEMENT', 0, ?, 0, ?)",
        { bid, region_name, due, ref or "VAT settlement" }
    )

    MySQL.update.await(
        "UPDATE economy_vat_accounts SET vat_settled_cents = vat_settled_cents + ? WHERE business_id = ? AND region_name = ?",
        { due_cents, bid, region_name }
    )

    exports['rsg-economy']:RecordCollectedTax(
        region_name,
        "vat_settlement",
        due,
        0,
        nil,
        citizenid,
        ref or "VAT settlement"
    )

    return due
end
exports("VAT_Settle", VAT_Settle)

------------------------------------------------------------
-- Notifications
------------------------------------------------------------
local function notify(src, title, msg, ntype, ms)
    TriggerClientEvent("ox_lib:notify", src, {
        title = title,
        description = msg,
        type = ntype,
        duration = ms or 6000
    })
end

------------------------------------------------------------
-- Region detection helper (via rsg-economy/_auth)
------------------------------------------------------------
local function getCallerRegionName(src)
    local ok, alias = pcall(function()
        return exports['rsg-economy']:GetPlayerRegionAlias(src)
    end)
    if ok and alias then
        return string.lower(alias)
    end
    return nil
end

------------------------------------------------------------
-- OWNER COMMAND: /vatmenu
------------------------------------------------------------
RSGCore.Commands.Add("vatmenu", "Open your VAT dashboard", {}, false, function(src, args)
    local Player = RSGCore.Functions.GetPlayer(src)
    if not Player then return end

    local citizenid = Player.PlayerData.citizenid
    local region    = getCallerRegionName(src)
    if not region then
        return notify(src, "VAT", "Could not determine your region.", "error")
    end

    local biz = MySQL.single.await(
        "SELECT * FROM economy_businesses WHERE citizenid = ? AND region_name = ? LIMIT 1",
        { citizenid, region }
    )
    if not biz then
        return notify(src, "VAT", "You do not own a business in this region.", "error")
    end

    local summary = VAT_GetSummary(citizenid, region)

    TriggerClientEvent('rsg-economy:openVatMenu', src, {
        business_name = biz.business_name or biz.name,
        region        = region,
        summary       = summary,
        citizenid     = citizenid
    })
end, "user")

------------------------------------------------------------
-- UI → Server Settlement Event
------------------------------------------------------------
RegisterNetEvent("vat:clientSettle", function(data)
    local src    = source
    local Player = RSGCore.Functions.GetPlayer(src)
    if not Player then return end

    local citizenid = data.citizenid
    local region    = data.region

    if Player.PlayerData.citizenid ~= citizenid then
        return notify(src, "VAT", "This is not your business.", "error")
    end

    local summary = VAT_GetSummary(citizenid, region)
    local net     = summary.net_due

    if net == 0 then
        return notify(src, "VAT", "Nothing to settle.", "inform")
    end

    -- IMPORTANT: keep money operations deterministic (whole dollars)
    if net > 0 then
        local pay = math.floor(net + 0.5)
        if pay <= 0 then
            return notify(src, "VAT", "Nothing to settle.", "inform")
        end

        if not Player.Functions.RemoveMoney("cash", pay, "vat-settlement") then
            return notify(src, "VAT", "Insufficient cash to settle VAT.", "error")
        end

        VAT_Settle(citizenid, region, "Owner VAT Settlement")
        notify(src, "VAT", ("You paid $%d in VAT."):format(pay), "success")
    else
        local refund = math.floor((-net) + 0.5)
        if refund <= 0 then
            return notify(src, "VAT", "Nothing to settle.", "inform")
        end

        Player.Functions.AddMoney("cash", refund, "vat-refund")
        VAT_Settle(citizenid, region, "VAT Refund")
        notify(src, "VAT", ("You received a refund of $%d."):format(refund), "success")
    end
end)

------------------------------------------------------------
-- GOVERNOR COMMANDS
------------------------------------------------------------
RSGCore.Commands.Add("vatreport", "VAT summary for business", {
    { name = "citizenid" },
    { name = "region_name" }
}, false, function(src, args)
    local citizenid = args[1]
    local region    = args[2] or getCallerRegionName(src)
    if not citizenid or not region then
        return notify(src, "VAT", "Usage: /vatreport <citizenid> [region]", "inform")
    end

    local summary = VAT_GetSummary(citizenid, region)
    local text = ("Region: %s\nOutput VAT: $%.2f\nInput VAT: $%.2f\nSettled: $%.2f\nNet Due: $%.2f")
        :format(region, summary.output, summary.input, summary.settled, summary.net_due)

    notify(src, "VAT Report", text, "success", 12000)
end)

RSGCore.Commands.Add("settlevat", "Manually settle VAT for a business", {
    { name = "citizenid" },
    { name = "region_name" }
}, false, function(src, args)
    local citizenid = args[1]
    local region    = args[2] or getCallerRegionName(src)

    local amt = VAT_Settle(citizenid, region, "Manual settlement")
    if amt > 0 then
        notify(src, "VAT", ("Settled $%.2f VAT for %s."):format(amt, citizenid), "success")
    else
        notify(src, "VAT", "Nothing to settle.", "inform")
    end
end)

-- /registerbusiness
RSGCore.Commands.Add('registerbusiness', 'Register a business in your current region', {
    { name = 'name', help = 'Business Name (e.g. Sundance Trading Co.)' }
}, false, function(src, args)
    local Player = RSGCore.Functions.GetPlayer(src)
    if not Player then return end

    local citizenid = Player.PlayerData.citizenid
    local region    = getCallerRegionName(src)

    if not region then
        return notify(src, 'Business', 'Unable to determine your region.', 'error', 7000)
    end

    if not isRegionVATEnabled(region) then
        return notify(src, 'Business', ('Business registration is not available in %s.'):format(region), 'error', 7000)
    end

    local name = table.concat(args or {}, ' ')
    name = (name or ''):gsub('^%s+', ''):gsub('%s+$', '')
    if name == '' then
        return notify(src, 'Business', 'Usage: /registerbusiness <Business Name>', 'inform', 8000)
    end

    if #name < 3 or #name > 64 then
        return notify(src, 'Business', 'Business name must be between 3 and 64 characters.', 'error', 8000)
    end

    local res = MySQL.single.await([[
        SELECT id FROM election_residents
        WHERE citizenid = ? AND LOWER(region_alias) = ?
        LIMIT 1
    ]], { citizenid, region })

    if not res then
        return notify(src, 'Business', 'You must be a registered resident of this region to open a business.', 'error', 8000)
    end

    local existing = MySQL.single.await([[
        SELECT id, business_name FROM economy_businesses
        WHERE citizenid = ? AND region_name = ?
        LIMIT 1
    ]], { citizenid, region })

    if existing then
        return notify(src, 'Business',
            ('You already own a business ("%s") in this region.'):format(existing.business_name),
            'error', 9000
        )
    end

    local fee = 0
    if Config and Config.VAT and Config.VAT.RegistrationFee then
        fee = tonumber(Config.VAT.RegistrationFee) or 0
    end

    if fee > 0 then
        if not Player.Functions.RemoveMoney('cash', fee, 'business-registration') then
            return notify(src, 'Business',
                ('You need $%d in cash to register a business.'):format(fee),
                'error', 9000
            )
        end
    end

    local biz = RSGEcon.SetBusiness(citizenid, {
        business_id = ('biz_%s_%s'):format(region, citizenid),
        citizenid = citizenid,
        region_name = region,
        business_name = name,
        vat_registered = true,
        license_type = 'general',
    })

    if biz and biz.id then
        ensureVATAccount(biz.id, region)
    end

    notify(src, 'Business',
        ('You registered "%s" as a business in %s%s.'):format(
            name, region,
            fee > 0 and (' (paid $' .. fee .. ' fee)') or ''
        ),
        'success', 9000
    )
end, 'user')

-- /vataudit
RSGCore.Commands.Add('vataudit', 'Open VAT audit panel for this region', {
    { name = 'region', help = 'Optional region alias (new_hanover, lemoyne, etc.)' }
}, false, function(source, args)
    local src    = source
    local Player = RSGCore.Functions.GetPlayer(src)
    if not Player then return end

    local region = args[1] and string.lower(args[1]) or getCallerRegionName(src)
    if not region then
        return notify(src, 'VAT Audit', 'Unable to determine region.', 'error', 8000)
    end

    local okPerm = false
    local ok, res = pcall(function()
        if exports['rsg-economy'] and exports['rsg-economy'].CanActOnRegion then
            return exports['rsg-economy']:CanActOnRegion(src, region, 'command.vataudit')
        end
    end)

    if ok and res then
        okPerm = true
    else
        if RSGCore.Functions.HasPermission(src, 'god') or RSGCore.Functions.HasPermission(src, 'admin') then
            okPerm = true
        end
    end

    if not okPerm then
        return notify(src, 'VAT Audit', 'You are not allowed to audit VAT in this region.', 'error', 8000)
    end

    local rows = MySQL.query.await([[
        SELECT
            b.id             AS business_id,
            b.business_name  AS business_name,
            b.citizenid      AS citizenid,
            COALESCE(a.vat_input_cents,   0) AS vat_input_cents,
            COALESCE(a.vat_output_cents,  0) AS vat_output_cents,
            COALESCE(a.vat_settled_cents, 0) AS vat_settled_cents
        FROM economy_businesses b
        LEFT JOIN economy_vat_accounts a
          ON a.business_id = b.id AND a.region_name = b.region_name
        WHERE b.region_name = ?
        ORDER BY b.business_name ASC
    ]], { region }) or {}

    if #rows == 0 then
        return notify(src, 'VAT Audit', ('No registered businesses found in %s.'):format(region), 'inform', 8000)
    end

    local businesses = {}
    for _, r in ipairs(rows) do
        local output  = (tonumber(r.vat_output_cents or 0) or 0) / 100
        local input   = (tonumber(r.vat_input_cents or 0) or 0) / 100
        local settled = (tonumber(r.vat_settled_cents or 0) or 0) / 100
        local net     = output - input - settled

        businesses[#businesses+1] = {
            business_id   = r.business_id,
            business_name = r.business_name,
            citizenid     = r.citizenid,
            region        = region,
            output        = output,
            input         = input,
            settled       = settled,
            net           = net
        }
    end

    TriggerClientEvent('rsg-economy:vatAuditOpen', src, {
        region     = region,
        businesses = businesses
    })
end, 'user')

------------------------------------------------------------
-- Server callback: fetch detailed VAT ledger for a business
------------------------------------------------------------
lib.callback.register('rsg-economy:getVatLedger', function(source, business_id, region)
    local src = source
    business_id = tonumber(business_id or 0) or 0
    if business_id <= 0 or not region then
        return {}
    end

    region = string.lower(region)

    local okPerm = false
    local ok, res = pcall(function()
        if exports['rsg-economy'] and exports['rsg-economy'].CanActOnRegion then
            return exports['rsg-economy']:CanActOnRegion(src, region, 'command.vataudit')
        end
    end)

    if ok and res then
        okPerm = true
    else
        if RSGCore.Functions.HasPermission(src, 'god') or RSGCore.Functions.HasPermission(src, 'admin') then
            okPerm = true
        end
    end

    if not okPerm then
        return {}
    end

    local ledger = MySQL.query.await([[
        SELECT direction, base_amount, tax_amount, tax_rate, ref_text, created_at
        FROM economy_vat_ledger
        WHERE business_id = ? AND region_name = ?
        ORDER BY created_at DESC
        LIMIT 25
    ]], { business_id, region }) or {}

    return ledger
end)

--========================================================--
-- AUTO VAT SETTLEMENT (triggered by cl_auto_vat.lua)
--========================================================--

RegisterNetEvent('rsg-economy:autoVatCollect', function()
    if not Config or not Config.VAT or not Config.VAT.AutoSettle then
        return
    end

    print('[rsg-economy] Auto VAT collect triggered.')

    -- For each VAT-enabled region, settle VAT for all businesses
    local enabledRegions
    if Config.VAT.EnabledGlobal then
        -- settle for ALL regions found in economy_businesses
        enabledRegions = nil
    else
        enabledRegions = {}
        for region, enabled in pairs(Config.VAT.RegionsEnabled or {}) do
            if enabled then
                enabledRegions[#enabledRegions+1] = region
            end
        end
    end

    local function makePlaceholders(n)
        local t = {}
        for i = 1, n do
            t[i] = "?"
        end
        return table.concat(t, ",")
    end

    local rows
    if enabledRegions == nil then
        rows = MySQL.query.await("SELECT DISTINCT citizenid, region_name FROM economy_businesses") or {}
    else
        if #enabledRegions == 0 then return end
        local placeholders = makePlaceholders(#enabledRegions)
        rows = MySQL.query.await(
            ("SELECT DISTINCT citizenid, region_name FROM economy_businesses WHERE region_name IN ("..placeholders..")"),
            enabledRegions
        ) or {}
    end

    for _, r in ipairs(rows) do
        local cid    = r.citizenid
        local region = r.region_name
        local amt    = VAT_Settle(cid, region, "Auto VAT settlement")
        if amt ~= 0 then
            print(('[rsg-economy] Auto VAT: settled %.2f for %s in %s'):format(amt, cid, region))
        end
    end
end)
