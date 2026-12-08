// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ITREXIdentityRegistry} from "../interfaces/ITREXIdentityRegistry.sol";

/**
 * @title MockTREXRegistry
 * @notice Minimal stand-in for Tokeny T-REX's `IdentityRegistry`. Mirrors the real
 *         read surface (`contains`, `identity`, `investorCountry`) so the adapter can
 *         be tested against it. NOT FOR PRODUCTION.
 */
contract MockTREXRegistry is ITREXIdentityRegistry {
    mapping(address => bool) private _hasIdentity;
    mapping(address => address) private _identity;
    mapping(address => uint16) private _country;

    function registerIdentity(address wallet, address onchainID, uint16 country) external {
        _hasIdentity[wallet] = true;
        _identity[wallet] = onchainID;
        _country[wallet] = country;
    }

    function deleteIdentity(address wallet) external {
        _hasIdentity[wallet] = false;
        _identity[wallet] = address(0);
        _country[wallet] = 0;
    }

    function contains(address wallet) external view returns (bool) {
        return _hasIdentity[wallet];
    }

    function identity(address wallet) external view returns (address) {
        return _identity[wallet];
    }

    function investorCountry(address wallet) external view returns (uint16) {
        return _country[wallet];
    }
}
