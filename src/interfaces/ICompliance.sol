// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/**
 * @title ICompliance
 * @notice Interface the permissioned token calls on every mint / transfer / burn.
 *         In production this is the T-REX (ERC-3643) ModularCompliance contract,
 *         which runs the pluggable restriction modules.
 */
interface ICompliance {
    function canTransfer(address from, address to, uint256 amount) external view returns (bool);
    function transferred(address from, address to, uint256 amount) external;
    function created(address to, uint256 amount) external;
    function destroyed(address from, uint256 amount) external;
}
