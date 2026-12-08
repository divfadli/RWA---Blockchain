// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/**
 * @title IAny2EVMMessageReceiver
 * @notice CCIP client interface: implemented by contracts that receive cross-chain
 *         messages. Mirrors Chainlink CCIP's `IAny2EVMMessageReceiver`.
 */
interface IAny2EVMMessageReceiver {
    /// @param message the CCIP message (source chain selector, sender, data, token amounts)
    function ccipReceive(ClientAny2EVMMessage calldata message) external;
}

/**
 * @title ClientAny2EVMMessage
 * @notice Subset of Chainlink CCIP's `Client.Any2EVMMessage`, plus the fields we use.
 *         Field order/types match the real library so a production router drops in.
 */
struct ClientAny2EVMMessage {
    bytes32 messageId;
    uint64 sourceChainSelector;
    bytes sender;
    bytes data;
    ClientEVMTokenAmount[] destTokenAmounts;
}

/// @notice Subset of Chainlink CCIP's `Client.EVMTokenAmount`.
struct ClientEVMTokenAmount {
    address token;
    uint256 amount;
}
