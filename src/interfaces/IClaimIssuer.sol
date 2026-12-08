// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/**
 * @title IClaimIssuer
 * @notice The ERC-735 `getClaim` read used to check an ONCHAINID claim.
 *         A trusted claim issuer writes an accreditation claim onto the investor's
 *         identity contract; `claim` is the issuer's signature and `data` the marker.
 */
interface IClaimIssuer {
    function getClaim(address identity, bytes32 topic, address issuer)
        external
        view
        returns (uint256 claim, uint256 data);
}
