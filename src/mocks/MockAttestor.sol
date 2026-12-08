// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IChainlinkAttestor} from "../interfaces/IChainlinkAttestor.sol";

/**
 * @title MockAttestor
 * @notice Test-only attestor allowing arbitrary attestations to be set.
 *         NOT FOR PRODUCTION.
 */
contract MockAttestor is IChainlinkAttestor {
    struct Data {
        bool valid;
        uint256 faceValue;
        uint64 maturity;
    }

    mapping(bytes32 => Data) internal _data;

    function set(bytes32 assetId, bool valid, uint256 faceValue, uint64 maturity) external {
        _data[assetId] = Data(valid, faceValue, maturity);
    }

    function isVerified(bytes32 assetId) external view returns (bool) {
        return _data[assetId].valid;
    }

    function attestation(bytes32 assetId) external view returns (bool valid, uint256 faceValue, uint64 maturity) {
        Data memory d = _data[assetId];
        return (d.valid, d.faceValue, d.maturity);
    }
}
