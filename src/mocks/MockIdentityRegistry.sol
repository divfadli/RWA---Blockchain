// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IIdentityRegistry} from "../interfaces/IIdentityRegistry.sol";

/**
 * @title MockIdentityRegistry
 * @notice Test-only registry standing in for T-REX (ERC-3643) IdentityRegistry.
 *         NOT FOR PRODUCTION.
 */
contract MockIdentityRegistry is IIdentityRegistry {
    mapping(address => bool) public verified;
    mapping(address => bool) public sanctioned;
    mapping(address => uint16) public country;
    mapping(address => bool) public accredited;

    function setVerified(address wallet, bool ok) external {
        verified[wallet] = ok;
    }

    function setSanctioned(address wallet, bool ok) external {
        sanctioned[wallet] = ok;
    }

    function setCountry(address wallet, uint16 code) external {
        country[wallet] = code;
    }

    function setAccredited(address wallet, bool ok) external {
        accredited[wallet] = ok;
    }

    function contains(address wallet) external view returns (bool) {
        return verified[wallet];
    }

    function isSanctioned(address wallet) external view returns (bool) {
        return sanctioned[wallet];
    }

    function countryOf(address wallet) external view returns (uint16) {
        return country[wallet];
    }

    function isAccredited(address wallet) external view returns (bool) {
        return accredited[wallet];
    }
}
