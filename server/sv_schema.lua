local function exec(sql)
    local ok, err = pcall(MySQL.query.await, sql)
    if not ok then
        print(('[rsg-economy] schema error: %s'):format(tostring(err)))
        return false
    end
    return true
end

local function scalar(sql, params)
    local ok, result = pcall(MySQL.scalar.await, sql, params or {})
    if not ok then
        return nil
    end
    return result
end

local function tableExists(name)
    return tonumber(scalar('SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = ?', { name }) or 0) > 0
end

local function columnExists(tableName, columnName)
    return tonumber(scalar('SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = ? AND COLUMN_NAME = ?', {
        tableName,
        columnName,
    }) or 0) > 0
end

local function ensureColumn(tableName, definition, columnName)
    if columnExists(tableName, columnName) then
        return true
    end

    return exec(('ALTER TABLE `%s` ADD COLUMN %s'):format(tableName, definition))
end

CreateThread(function()
    exec([[
        CREATE TABLE IF NOT EXISTS `economy_tax_rates` (
            `id` BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
            `region_name` VARCHAR(64) NOT NULL,
            `tax_category` VARCHAR(64) NOT NULL,
            `rate_basis_points` INT NOT NULL DEFAULT 0,
            `enabled` TINYINT(1) NOT NULL DEFAULT 1,
            `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
            `updated_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
            PRIMARY KEY (`id`),
            UNIQUE KEY `ux_economy_tax_rates_region_category` (`region_name`, `tax_category`)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
    ]])

    exec([[
        CREATE TABLE IF NOT EXISTS `economy_region_accounts` (
            `id` BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
            `region_name` VARCHAR(64) NOT NULL,
            `account_type` VARCHAR(32) NOT NULL,
            `balance_cents` BIGINT NOT NULL DEFAULT 0,
            `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
            `updated_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
            PRIMARY KEY (`id`),
            UNIQUE KEY `ux_economy_region_accounts_region_type` (`region_name`, `account_type`)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
    ]])

    exec([[
        CREATE TABLE IF NOT EXISTS `economy_transactions` (
            `id` BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
            `business_id` BIGINT UNSIGNED NULL,
            `region_name` VARCHAR(64) NOT NULL,
            `transaction_type` VARCHAR(64) NOT NULL,
            `tax_category` VARCHAR(64) NOT NULL,
            `direction` VARCHAR(16) NOT NULL DEFAULT 'credit',
            `gross_cents` BIGINT NOT NULL DEFAULT 0,
            `tax_cents` BIGINT NOT NULL DEFAULT 0,
            `net_cents` BIGINT NOT NULL DEFAULT 0,
            `reference` VARCHAR(255) NULL,
            `metadata_json` LONGTEXT NULL,
            `actor_source` INT NULL,
            `actor_citizenid` VARCHAR(64) NULL,
            `counterparty_citizenid` VARCHAR(64) NULL,
            `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
            PRIMARY KEY (`id`),
            KEY `idx_economy_transactions_region_created` (`region_name`, `created_at`),
            KEY `idx_economy_transactions_business_created` (`business_id`, `created_at`)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
    ]])

    exec([[
        CREATE TABLE IF NOT EXISTS `economy_businesses` (
            `id` BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
            `business_id` VARCHAR(64) NULL,
            `citizenid` VARCHAR(64) NULL,
            `region_name` VARCHAR(64) NOT NULL,
            `business_name` VARCHAR(128) NOT NULL,
            `license_type` VARCHAR(64) NOT NULL DEFAULT 'general',
            `vat_registered` TINYINT(1) NOT NULL DEFAULT 1,
            `status` VARCHAR(32) NOT NULL DEFAULT 'active',
            `metadata_json` LONGTEXT NULL,
            `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
            `updated_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
            PRIMARY KEY (`id`),
            UNIQUE KEY `ux_economy_businesses_business_id` (`business_id`),
            UNIQUE KEY `ux_economy_businesses_owner_region` (`citizenid`, `region_name`)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
    ]])

    ensureColumn('economy_businesses', "`business_name` VARCHAR(128) NOT NULL DEFAULT 'Business'", 'business_name')
    ensureColumn('economy_businesses', "`license_type` VARCHAR(64) NOT NULL DEFAULT 'general'", 'license_type')
    ensureColumn('economy_businesses', "`vat_registered` TINYINT(1) NOT NULL DEFAULT 1", 'vat_registered')
    ensureColumn('economy_businesses', "`status` VARCHAR(32) NOT NULL DEFAULT 'active'", 'status')
    ensureColumn('economy_businesses', "`metadata_json` LONGTEXT NULL", 'metadata_json')
    ensureColumn('economy_businesses', "`updated_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP", 'updated_at')
    ensureColumn('economy_businesses', "`business_id` VARCHAR(64) NULL", 'business_id')

    if columnExists('economy_businesses', 'name') then
        exec("UPDATE `economy_businesses` SET `business_name` = `name` WHERE (`business_name` IS NULL OR `business_name` = '' OR `business_name` = 'Business') AND `name` IS NOT NULL AND `name` <> ''")
    end
    exec("UPDATE `economy_businesses` SET `business_id` = CONCAT('biz_', `id`) WHERE (`business_id` IS NULL OR `business_id` = '')")

    exec([[
        CREATE TABLE IF NOT EXISTS `economy_business_accounts` (
            `id` BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
            `business_id` BIGINT UNSIGNED NOT NULL,
            `balance_cents` BIGINT NOT NULL DEFAULT 0,
            `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
            `updated_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
            PRIMARY KEY (`id`),
            UNIQUE KEY `ux_economy_business_accounts_business` (`business_id`)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
    ]])

    exec([[
        CREATE TABLE IF NOT EXISTS `economy_vat_accounts` (
            `id` BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
            `business_id` BIGINT UNSIGNED NOT NULL,
            `region_name` VARCHAR(64) NOT NULL,
            `vat_input_cents` BIGINT NOT NULL DEFAULT 0,
            `vat_output_cents` BIGINT NOT NULL DEFAULT 0,
            `vat_settled_cents` BIGINT NOT NULL DEFAULT 0,
            `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
            `updated_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
            PRIMARY KEY (`id`),
            UNIQUE KEY `ux_economy_vat_accounts_business_region` (`business_id`, `region_name`)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
    ]])

    exec([[
        CREATE TABLE IF NOT EXISTS `economy_vat_ledger` (
            `id` BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
            `business_id` BIGINT UNSIGNED NOT NULL,
            `region_name` VARCHAR(64) NOT NULL,
            `direction` VARCHAR(16) NOT NULL,
            `base_amount` DECIMAL(12,2) NOT NULL DEFAULT 0,
            `tax_amount` DECIMAL(12,2) NOT NULL DEFAULT 0,
            `tax_rate` DECIMAL(7,2) NOT NULL DEFAULT 0,
            `ref_text` VARCHAR(255) NULL,
            `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
            PRIMARY KEY (`id`),
            KEY `idx_economy_vat_ledger_business_created` (`business_id`, `created_at`)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
    ]])

    if tableExists('economy_taxes') then
        exec([[
            INSERT IGNORE INTO `economy_tax_rates` (`region_name`, `tax_category`, `rate_basis_points`, `enabled`)
            SELECT `region_name`, `tax_category`, ROUND(`tax_percent` * 100), 1
            FROM `economy_taxes`
        ]])
    end

    if tableExists('economy_revenue') then
        exec([[
            INSERT IGNORE INTO `economy_region_accounts` (`region_name`, `account_type`, `balance_cents`)
            SELECT `region_name`, 'revenue', `balance_cents`
            FROM `economy_revenue`
        ]])
    end

    if tableExists('economy_treasury') and Config and type(Config.StateDistricts) == 'table' then
        local hashToRegion = {}
        for stateKey in pairs(Config.StateDistricts) do
            local k = stateKey:upper()
            if not k:find('^STATE_') then
                k = 'STATE_' .. k
            end
            hashToRegion[string.lower(string.format('0x%08X', GetHashKey(k)))] = RSGEcon.NormalizeName(k:gsub('^STATE_', ''))
        end

        local rows = MySQL.query.await('SELECT region_hash, balance FROM economy_treasury') or {}
        for _, row in ipairs(rows) do
            local regionName = hashToRegion[string.lower(tostring(row.region_hash or ''))]
            if regionName then
                MySQL.insert.await([[
                    INSERT IGNORE INTO economy_region_accounts (region_name, account_type, balance_cents)
                    VALUES (?, 'treasury', ?)
                ]], { regionName, (tonumber(row.balance or 0) or 0) * 100 })
            end
        end
    end

    print('[rsg-economy] Schema bootstrap complete.')
end)
