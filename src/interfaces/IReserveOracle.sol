// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/**
 * @title IReserveOracle
 * @notice Read interface to a Proof-of-Reserve feed, used by the funding vault to
 *         refuse lending beyond the value of attested offchain reserves.
 *         Satisfied by `ProofOfReserve`.
 */
interface IReserveOracle {
    /// @notice true when reserves cover `outstanding` AND the attestation is fresh.
    function isFullyBacked(uint256 outstanding) external view returns (bool);

    /// @notice Latest attested reserve value in settlement-token decimals.
    function reserves() external view returns (uint256);
}
