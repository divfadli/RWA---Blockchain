// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IFunctionsRouter} from "@chainlink/contracts/src/v0.8/functions/v1_0_0/interfaces/IFunctionsRouter.sol";
import {IFunctionsClient} from "@chainlink/contracts/src/v0.8/functions/v1_0_0/interfaces/IFunctionsClient.sol";
import {FunctionsResponse} from "@chainlink/contracts/src/v0.8/functions/v1_0_0/libraries/FunctionsResponse.sol";

/**
 * @title MockFunctionsRouter
 * @notice Test-only Chainlink Functions router stand-in. It records the request and lets a
 *         test deliver the DON response back to the consumer, mirroring the real flow where
 *         the consumer's `handleOracleFulfillment` requires `msg.sender == router`.
 *         The billing-only surface (`fulfill`, proposal set, pause) is stubbed out.
 *         NOT FOR PRODUCTION.
 */
contract MockFunctionsRouter is IFunctionsRouter {
    struct Request {
        uint64 subscriptionId;
        bytes data;
        uint16 dataVersion;
        uint32 callbackGasLimit;
        bytes32 donId;
        address client;
    }

    mapping(bytes32 => Request) public requests;
    bytes32[] public requestIds;

    event RequestRecorded(bytes32 indexed requestId, address indexed client, uint64 subscriptionId);
    event Fulfilled(bytes32 indexed requestId, address indexed client);

    /// @inheritdoc IFunctionsRouter
    function sendRequest(
        uint64 subscriptionId,
        bytes calldata data,
        uint16 dataVersion,
        uint32 callbackGasLimit,
        bytes32 donId
    ) external returns (bytes32 requestId) {
        requestId = keccak256(abi.encode(msg.sender, subscriptionId, data, callbackGasLimit, donId, requestIds.length));
        requests[requestId] = Request({
            subscriptionId: subscriptionId,
            data: data,
            dataVersion: dataVersion,
            callbackGasLimit: callbackGasLimit,
            donId: donId,
            client: msg.sender
        });
        requestIds.push(requestId);
        emit RequestRecorded(requestId, msg.sender, subscriptionId);
    }

    /// @notice Deliver a DON response to the client that issued the request.
    function deliver(bytes32 requestId, bytes calldata response, bytes calldata err) external {
        address client = requests[requestId].client;
        require(client != address(0), "MOCKROUTER: unknown request");
        // Emit before the callback so the log cannot be reordered by a re-entrant client.
        emit Fulfilled(requestId, client);
        IFunctionsClient(client).handleOracleFulfillment(requestId, response, err);
    }

    /// @notice Last request id issued to `client` (convenience for tests).
    function lastRequestId(address client) external view returns (bytes32) {
        for (uint256 i = requestIds.length; i > 0; i--) {
            bytes32 id = requestIds[i - 1];
            if (requests[id].client == client) return id;
        }
        revert("MOCKROUTER: no request");
    }

    function requestCount() external view returns (uint256) {
        return requestIds.length;
    }

    // ---- Stubbed IFunctionsRouter surface (billing / route admin, unused in tests) ----
    // These bodies are intentionally empty: they exist only so the mock satisfies the
    // router interface. The consumer never calls them.
    // forge-lint: disable-start(empty-block)
    function getAllowListId() external pure returns (bytes32) {
        return bytes32(0);
    }

    function setAllowListId(bytes32) external {}

    function getAdminFee() external pure returns (uint72) {
        return 0;
    }

    function sendRequestToProposed(
        uint64 subscriptionId,
        bytes calldata data,
        uint16 dataVersion,
        uint32 callbackGasLimit,
        bytes32 donId
    ) external returns (bytes32) {
        return this.sendRequest(subscriptionId, data, dataVersion, callbackGasLimit, donId);
    }

    function fulfill(bytes memory, bytes memory, uint96, uint96, address, FunctionsResponse.Commitment memory)
        external
        pure
        returns (FunctionsResponse.FulfillResult, uint96)
    {
        revert("MOCKROUTER: no billing");
    }

    function isValidCallbackGasLimit(uint64, uint32) external pure {
        return;
    }

    function getContractById(bytes32) external pure returns (address) {
        return address(0);
    }

    function getProposedContractById(bytes32) external pure returns (address) {
        return address(0);
    }

    function getProposedContractSet() external pure returns (bytes32[] memory, address[] memory) {
        return (new bytes32[](0), new address[](0));
    }

    function proposeContractsUpdate(bytes32[] memory, address[] memory) external {}

    function updateContracts() external {}

    function pause() external {}

    function unpause() external {}
    // forge-lint: disable-end(empty-block)
}
