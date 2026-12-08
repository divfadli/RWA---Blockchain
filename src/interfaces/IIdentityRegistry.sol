// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/**
 * @title IIdentityRegistry
 * @notice Minimal read interface to the ONCHAINID-backed identity registry.
 *         In production this is satisfied by the T-REX (ERC-3643) IdentityRegistry.
 */
interface IIdentityRegistry {
    /// @notice true when the wallet holds all required valid claims.
    function contains(address wallet) external view returns (bool);
    /// @notice OFAC / high-risk flag keyed by wallet.
    function isSanctioned(address wallet) external view returns (bool);
    /// @notice ISO-3166 numeric country code bound to the wallet's claims.
    function countryOf(address wallet) external view returns (uint16);
    /// @notice Accreditation flag from the wallet's claims.
    function isAccredited(address wallet) external view returns (bool);
}
