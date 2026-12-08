// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {IIdentityRegistry} from "./interfaces/IIdentityRegistry.sol";
import {ITREXIdentityRegistry} from "./interfaces/ITREXIdentityRegistry.sol";
import {IClaimIssuer} from "./interfaces/IClaimIssuer.sol";

/**
 * @title TREXIdentityAdapter
 * @notice Bridges Tokeny T-REX's `IdentityRegistry` to the MVP's narrow
 *         `IIdentityRegistry` (contains / isSanctioned / countryOf / isAccredited),
 *         so `ReceivaToken` can point at a real T-REX registry without changing the
 *         token, compliance modules, or tests.
 *
 * Accreditation: ONCHAINID-first
 * -----------------------------
 * T-REX has no `isAccredited`. The authoritative source is the investor's ONCHAINID
 * (ERC-734/735) claim store: a *trusted claim issuer* writes an accreditation claim
 * (`topic` + signature) onto the identity contract. This adapter answers `isAccredited`
 * by checking that claim directly, and only falls back to an operator flag when no
 * ONCHAINID claim is available.
 *
 * The fallback is a trust point and is deliberately explicit:
 *   - it is **off by default** (`operatorAccreditationEnabled = false`);
 *   - while enabled, `accreditationSourceOf` reports `2` (operator) rather than `1`
 *     (ONCHAINID claim), so an auditor can see per wallet where eligibility came from;
 *   - `setOperatorAccredited` reverts while the fallback is off, so provenance cannot be
 *     quietly bypassed.
 *
 * Sanctions: `isSanctioned` stays operator-maintained. Sanctions are an AML/offchain
 * concern with no ONCHAINID equivalent; drive it from your screening provider.
 *
 * NOT audit-ready — migration helper only.
 */
contract TREXIdentityAdapter is IIdentityRegistry, Ownable2Step {
    /// @notice Accreditation source reported per wallet by `accreditationSourceOf`.
    uint8 public constant SOURCE_NONE = 0;
    uint8 public constant SOURCE_ONCHAINID = 1;
    uint8 public constant SOURCE_OPERATOR = 2;

    ITREXIdentityRegistry public immutable trexRegistry;

    /// @notice True when an operator flag may be used when no ONCHAINID claim exists.
    bool public operatorAccreditationEnabled;

    /// @notice Operator-maintained sanctions flag (T-REX/ONCHAINID have no equivalent).
    mapping(address => bool) public sanctioned;
    /// @dev Operator fallback flag, consulted only while `operatorAccreditationEnabled`.
    mapping(address => bool) internal _operatorAccredited;

    /// @dev ONCHAINID accreditation claim to trust (issuer + topic).
    address internal _accClaimIssuer;
    bytes32 internal _accClaimTopic;
    bool internal _accClaimConfigured;

    event SanctionedUpdated(address indexed wallet, bool sanctioned);
    event OperatorAccreditedUpdated(address indexed wallet, bool accredited);
    event OperatorAccreditationToggled(bool enabled);
    event AccreditationClaimUpdated(address indexed issuer, bytes32 indexed topic);

    constructor(address initialOwner, address trexRegistry_) Ownable(initialOwner) {
        require(trexRegistry_ != address(0), "ADAPTER: zero registry");
        trexRegistry = ITREXIdentityRegistry(trexRegistry_);
    }

    // ---- IIdentityRegistry (consumed by the token + compliance modules) ----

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
        if (_hasOnchainAccreditation(wallet)) return true;
        return operatorAccreditationEnabled && _operatorAccredited[wallet];
    }

    // ---- Transparency helpers ----

    /// @notice Where a wallet's accreditation came from: 0 none, 1 ONCHAINID claim, 2 operator.
    function accreditationSourceOf(address wallet) external view returns (uint8) {
        if (_hasOnchainAccreditation(wallet)) return SOURCE_ONCHAINID;
        if (operatorAccreditationEnabled && _operatorAccredited[wallet]) return SOURCE_OPERATOR;
        return SOURCE_NONE;
    }

    /// @notice True when the wallet's ONCHAINID holds an accreditation claim from the
    ///         trusted issuer configured on this adapter.
    function hasOnchainAccreditation(address wallet) external view returns (bool) {
        return _hasOnchainAccreditation(wallet);
    }

    /// @notice The trusted accreditation claim currently configured (issuer + topic).
    function accreditationClaim() external view returns (address issuer, bytes32 topic) {
        return (_accClaimIssuer, _accClaimTopic);
    }

    /// @notice ONCHAINID contract for a wallet (pass-through, for UIs/auditors).
    function identityOf(address wallet) external view returns (address) {
        return trexRegistry.identity(wallet);
    }

    /// @dev Reads (claim, data) from the trusted issuer for this wallet's identity.
    ///      A non-zero `claim` (the issuer's signature) plus `data == 1` is the
    ///      accredited marker.
    function _hasOnchainAccreditation(address wallet) internal view returns (bool) {
        if (!_accClaimConfigured) return false;
        address identity = trexRegistry.identity(wallet);
        if (identity == address(0)) return false;
        (uint256 claim, uint256 data) =
            IClaimIssuer(_accClaimIssuer).getClaim(identity, _accClaimTopic, _accClaimIssuer);
        return claim != 0 && data == 1;
    }

    // ---- Admin ----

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

    /// @notice Operator fallback accreditation. Reverts while the fallback is disabled.
    function setOperatorAccredited(address wallet, bool value) external onlyOwner {
        require(operatorAccreditationEnabled, "ADAPTER: operator accreditation off");
        _operatorAccredited[wallet] = value;
        emit OperatorAccreditedUpdated(wallet, value);
    }

    /// @notice Enable/disable the operator accreditation fallback.
    function setOperatorAccreditation(bool enabled) external onlyOwner {
        operatorAccreditationEnabled = enabled;
        emit OperatorAccreditationToggled(enabled);
    }

    /// @notice Clear BOTH operator flags for a wallet (call when a T-REX identity is
    ///         deleted), so a re-registered address cannot inherit stale state.
    function clearOperatorFlags(address wallet) external onlyOwner {
        if (sanctioned[wallet]) {
            sanctioned[wallet] = false;
            emit SanctionedUpdated(wallet, false);
        }
        if (_operatorAccredited[wallet]) {
            _operatorAccredited[wallet] = false;
            emit OperatorAccreditedUpdated(wallet, false);
        }
    }

    /// @notice Configure the ONCHAINID accreditation claim to trust. A zero issuer or topic
    ///         disables the onchain check (leaving only the operator fallback) — that is the
    ///         intended "clear" operation, so a zero address is accepted here on purpose.
    // forge-lint: disable-next-item(missing-zero-check)
    function setAccreditationClaim(address issuer, bytes32 topic) external onlyOwner {
        // forge-lint: disable-next-line(missing-zero-check)
        _accClaimIssuer = issuer;
        _accClaimTopic = topic;
        _accClaimConfigured = issuer != address(0) && topic != bytes32(0);
        // forge-lint: disable-next-line(missing-zero-check)
        emit AccreditationClaimUpdated(issuer, topic);
    }
}
