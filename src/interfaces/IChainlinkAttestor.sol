// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/**
 * @title IChainlinkAttestor
 * @notice Read interface the asset registry uses to gate minting on a verified
 *         offchain attestation (Chainlink Functions consumer implements this).
 */
interface IChainlinkAttestor {
    /// @return valid  true when the offchain legal document / asset is verified
    function isVerified(bytes32 assetId) external view returns (bool valid);

    /// @return valid     true when verified
    /// @return faceValue face value in settlement-token decimals
    /// @return maturity  unix timestamp of maturity
    function attestation(bytes32 assetId) external view returns (bool valid, uint256 faceValue, uint64 maturity);
}
