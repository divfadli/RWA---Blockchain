// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {IIdentityRegistry} from "./interfaces/IIdentityRegistry.sol";
import {ITREXIdentityRegistry} from "./interfaces/ITREXIdentityRegistry.sol";

/**
 * @title TREXIdentityAdapter
 * @notice Bridges Tokeny T-REX's `IdentityRegistry` to the MVP's narrow
 *         `IIdentityRegistry` (contains / isSanctioned / countryOf / isAccredited),
 *         so `ReceivaToken` can point at a real T-REX registry without changing the
 *         token, compliance modules, or tests.
 *
 * Why an adapter rather than editing the token:
 *   - `contains` and `countryOf` map 1:1.
 *   - T-REX has **no** `isSanctioned` and no `isAccredited` concept. Sanctions is an
 *     offchain/AML concern and accreditation is a jurisdiction-specific claim. This
 *     adapter lets the operator maintain those two flags explicitly while the
 *     authoritative identity/eligibility comes from T-REX.
 *
 * WARNING — the two operator-maintained flags are a trust point. In production, drive
 * them from your AML provider / transfer-agent system (or replace them with ONCHAINID
 * claim checks). This adapter does NOT make them trustless.
 *
 * NOT audit-ready — migration helper only.
 */
contract TREXIdentityAdapter is IIdentityRegistry, Ownable {
    ITREXIdentityRegistry public immutable trexRegistry;

    /// @notice Operator-maintained sanctions flag (T-REX has no equivalent).
    mapping(address => bool) public sanctioned;
    /// @notice Operator-maintained accreditation flag (regime-specific claim).
    mapping(address => bool) public accredited;

    event SanctionedUpdated(address indexed wallet, bool sanctioned);
    event AccreditedUpdated(address indexed wallet, bool accredited);

    constructor(address initialOwner, address trexRegistry_) Ownable(initialOwner) {
        require(trexRegistry_ != address(0), "ADAPTER: zero registry");
        trexRegistry = ITREXIdentityRegistry(trexRegistry_);
    }

    /// @inheritdoc IIdentityRegistry
    function contains(address wallet) external view returns (bool) {
        return trexRegistry.contains(wallet);
    }

    /// @inheritdoc IIdentityRegistry
    function isSanctioned(address wallet) external view returns (bool) {
        return sanctioned[wallet];
    }

    /// @inheritdoc IIdentityRegistry
    function countryOf(address wallet) external view returns (uint16) {
        return trexRegistry.investorCountry(wallet);
    }

    /// @inheritdoc IIdentityRegistry
    function isAccredited(address wallet) external view returns (bool) {
        return accredited[wallet];
    }

    /// @notice ONCHAINID contract for a wallet (pass-through, for UIs/auditors).
    function identityOf(address wallet) external view returns (address) {
        return trexRegistry.identity(wallet);
    }

    /// @notice Walk the token's bound registry to this adapter after migration.
    /// @dev `ReceivaToken.setIdentityRegistry(address(this))` — done by the token owner.

    function setSanctioned(address wallet, bool value) external onlyOwner {
        sanctioned[wallet] = value;
        emit SanctionedUpdated(wallet, value);
    }

    /// @notice Batch version for sanctions list refreshes.
    function setSanctionedBatch(address[] calldata wallets, bool value) external onlyOwner {
        for (uint256 i = 0; i < wallets.length; i++) {
            sanctioned[wallets[i]] = value;
            emit SanctionedUpdated(wallets[i], value);
        }
    }

    function setAccredited(address wallet, bool value) external onlyOwner {
        accredited[wallet] = value;
        emit AccreditedUpdated(wallet, value);
    }

    /// @notice Clear BOTH operator flags for a wallet. Call this when a T-REX identity
    ///         is deleted, so a wallet that is later re-registered at the same address
    ///         does not inherit stale accreditation/sanctions state.
    function clearOperatorFlags(address wallet) external onlyOwner {
        if (sanctioned[wallet]) {
            sanctioned[wallet] = false;
            emit SanctionedUpdated(wallet, false);
        }
        if (accredited[wallet]) {
            accredited[wallet] = false;
            emit AccreditedUpdated(wallet, false);
        }
    }
}
