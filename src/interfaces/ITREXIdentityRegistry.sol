// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/**
 * @title ITREXIdentityRegistry
 * @notice The subset of Tokeny T-REX's `IIdentityRegistry` that the RWA MVP consumes.
 *         Real T-REX exposes more (registerIdentity, updateIdentity, deleteIdentity,
 *         investorCountry, ...). We code against the stable read surface.
 */
interface ITREXIdentityRegistry {
    /// @notice true when the wallet is registered (holds a valid ONCHAINID).
    function contains(address wallet) external view returns (bool);

    /// @notice the wallet's ONCHAINID contract (ERC-734/735).
    function identity(address wallet) external view returns (address);

    /// @notice ISO-3166 numeric country code bound to the wallet.
    function investorCountry(address wallet) external view returns (uint16);
}
