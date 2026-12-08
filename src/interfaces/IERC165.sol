// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/**
 * @title IERC165
 * @notice Standard ERC-165 interface detection. CCIP routers call `supportsInterface`
 *         to confirm a receiver implements `IAny2EVMMessageReceiver` before delivering.
 */
interface IERC165 {
    function supportsInterface(bytes4 interfaceId) external view returns (bool);
}
