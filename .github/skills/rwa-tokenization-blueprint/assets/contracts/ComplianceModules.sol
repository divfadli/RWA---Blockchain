// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/**
 * @title Compliance Modules
 * @notice Reference restriction modules that plug into ERC-3643
 *         ModularCompliance to enforce transfer rules at the token layer.
 *
 * MVP/blueprint template — NOT audit-ready. Each interface mirrors the
 * IModule shape used by the T-REX / ERC-3643 suite.
 */

interface IModule {
    function moduleCheck(
        address from,
        address to,
        uint256 amount,
        address compliance
    ) external view returns (bool);
    function moduleTransferAction(address from, address to, uint256 amount) external;
    function moduleMintAction(address to, uint256 amount) external;
    function moduleBurnAction(address from, uint256 amount) external;
}

interface IIdentityRegistryView {
    function contains(address wallet) external view returns (bool);
    /// OFAC/high-risk flags keyed by wallet.
    function isSanctioned(address wallet) external view returns (bool);
    /// ISO-3166 numeric country code bound to the wallet's ONCHAINID claims.
    function countryOf(address wallet) external view returns (uint16);
    /// Accreditation flag from the wallet's ONCHAINID claims.
    function isAccredited(address wallet) external view returns (bool);
}

/// @notice Blocks wallets in disallowed / sanctioned jurisdictions.
contract CountryRestrictModule is IModule {
    IIdentityRegistryView public immutable registry;
    mapping(uint16 => bool) public blockedCountry;

    constructor(address registry_) { registry = IIdentityRegistryView(registry_); }

    function setCountryBlocked(uint16 countryCode, bool blocked) external {
        blockedCountry[countryCode] = blocked;
    }

    function moduleCheck(address from, address to, uint256, address) external view returns (bool) {
        if (registry.isSanctioned(from) || registry.isSanctioned(to)) return false;
        if (blockedCountry[registry.countryOf(to)]) return false;
        return true;
    }

    function moduleTransferAction(address, address, uint256) external {}
    function moduleMintAction(address, uint256) external {}
    function moduleBurnAction(address, uint256) external {}
}

/// @notice Restricts holding to accredited investors only.
contract AccreditationModule is IModule {
    IIdentityRegistryView public immutable registry;
    bool public enabled = true;

    constructor(address registry_) { registry = IIdentityRegistryView(registry_); }

    function setEnabled(bool enabled_) external { enabled = enabled_; }

    function moduleCheck(address from, address to, uint256, address) external view returns (bool) {
        if (!enabled) return true;
        if (to == address(0)) return true; // burns allowed
        if (!registry.isAccredited(to)) return false;
        return true;
    }

    function moduleTransferAction(address, address, uint256) external {}
    function moduleMintAction(address, uint256) external {}
    function moduleBurnAction(address, uint256) external {}
}

/// @notice Enforces a lockup before transfers are allowed.
contract TransferLockModule is IModule {
    mapping(address => uint64) public unlockAt;

    function setLock(address wallet, uint64 timestamp) external { unlockAt[wallet] = timestamp; }

    function moduleCheck(address from, address, uint256, address) external view returns (bool) {
        if (from == address(0)) return true; // mints allowed
        return block.timestamp >= unlockAt[from];
    }

    function moduleTransferAction(address, address, uint256) external {}
    function moduleMintAction(address, uint256) external {}
    function moduleBurnAction(address, uint256) external {}
}
