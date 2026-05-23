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
    PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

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

CREATE TABLE IF NOT EXISTS `economy_business_accounts` (
    `id` BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `business_id` BIGINT UNSIGNED NOT NULL,
    `balance_cents` BIGINT NOT NULL DEFAULT 0,
    `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `updated_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    UNIQUE KEY `ux_economy_business_accounts_business` (`business_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
