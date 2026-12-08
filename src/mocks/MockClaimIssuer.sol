// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IClaimIssuer} from "../interfaces/IClaimIssuer.sol";

/**
 * @title MockClaimIssuer
 * @notice Test-only ONCHAINID (ERC-735) claim store. A test plays the trusted issuer and
 *         writes an accreditation claim onto an identity contract address.
 *         NOT FOR PRODUCTION.
 */
contract MockClaimIssuer is IClaimIssuer {
    struct Claim {
        uint256 claim;
        uint256 data;
    }

    mapping(address identity => mapping(bytes32 topic => mapping(address issuer => Claim))) internal _claims;

    /// @notice Write a claim exactly as a trusted issuer would (claim = signature, data = marker).
    function setClaim(address identity, bytes32 topic, address issuer, uint256 claim, uint256 data) external {
        _claims[identity][topic][issuer] = Claim({claim: claim, data: data});
    }

    /// @notice Convenience: write a valid accreditation claim (non-zero signature, data = 1).
    function issueAccreditation(address identity, bytes32 topic, address issuer) external {
        _claims[identity][topic][issuer] = Claim({claim: 1, data: 1});
    }

    function revokeClaim(address identity, bytes32 topic, address issuer) external {
        delete _claims[identity][topic][issuer];
    }

    function getClaim(address identity, bytes32 topic, address issuer) external view returns (uint256, uint256) {
        Claim memory c = _claims[identity][topic][issuer];
        return (c.claim, c.data);
    }
}
