// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/**
 * @title ChainlinkAttestor
 * @notice Reference Chainlink Functions consumer that fetches and verifies
 *         offchain asset data (invoice status, debtor confirmation, repayment)
 *         and stores a signed attestation the ReceivableRegistry consumes.
 *
 * MVP/blueprint template — NOT audit-ready. Wire to the live Chainlink
 * Functions router + DON for your target network before use.
 *
 * This template already inherits the real `FunctionsClient`, so fulfillment is
 * restricted to the router. The repo implementation (`src/ChainlinkAttestor.sol`)
 * additionally bounds `gasLimit`, clears consumed requests, and emits a
 * per-asset request event.
 */
import {FunctionsClient} from "@chainlink/contracts/src/v0.8/functions/v1_0_0/FunctionsClient.sol";
import {FunctionsRequest} from "@chainlink/contracts/src/v0.8/functions/v1_0_0/libraries/FunctionsRequest.sol";

contract ChainlinkAttestor is FunctionsClient {
    using FunctionsRequest for FunctionsRequest.Request;

    struct Attestation {
        bool valid;
        uint256 faceValue;
        uint64 maturity;
        uint64 attestedAt;
    }

    bytes32 public donId;
    uint64 public subscriptionId;
    uint32 public gasLimit = 300_000;

    mapping(bytes32 => Attestation) public attestations; // assetId => attestation
    mapping(bytes32 => bytes32) public pendingRequest;   // requestId => assetId

    event AttestationStored(bytes32 indexed assetId, uint256 faceValue, uint64 maturity);
    event RequestSent(bytes32 indexed requestId, bytes32 indexed assetId);

    constructor(address router, bytes32 donId_, uint64 subscriptionId_)
        FunctionsClient(router)
    {
        donId = donId_;
        subscriptionId = subscriptionId_;
    }

    function isVerified(bytes32 assetId) external view returns (bool) {
        Attestation memory a = attestations[assetId];
        return a.valid && a.attestedAt > 0;
    }

    /// @notice Read the attested (faceValue, maturity) for an asset. Required by the
    ///         ReceivableRegistry gate — must match `IChainlinkAttestor.attestation`.
    function attestation(bytes32 assetId)
        external
        view
        returns (bool valid, uint256 faceValue, uint64 maturity)
    {
        Attestation memory a = attestations[assetId];
        return (a.valid, a.faceValue, a.maturity);
    }

    /// @notice Kick off an offchain attestation request for an asset.
    function requestAttestation(bytes32 assetId, string calldata source, string[] calldata args)
        external
        returns (bytes32 requestId)
    {
        FunctionsRequest.Request memory req;
        req.initializeRequestForInlineJavaScript(source);
        if (args.length > 0) req.setArgs(args);

        requestId = _sendRequest(req.encodeCBOR(), subscriptionId, gasLimit, donId);
        pendingRequest[requestId] = assetId;
        emit RequestSent(requestId, assetId);
    }

    /// @dev DON callback. Expected response: abi.encode(bool, uint256, uint64).
    function fulfillRequest(bytes32 requestId, bytes memory response, bytes memory)
        internal
        override
    {
        bytes32 assetId = pendingRequest[requestId];
        require(assetId != bytes32(0), "ATTESTOR: unknown request");

        (bool valid, uint256 faceValue, uint64 maturity) = abi.decode(response, (bool, uint256, uint64));
        attestations[assetId] = Attestation({
            valid: valid,
            faceValue: faceValue,
            maturity: maturity,
            attestedAt: uint64(block.timestamp)
        });

        emit AttestationStored(assetId, faceValue, maturity);
    }

    function setDonId(bytes32 donId_) external { donId = donId_; }
    function setGasLimit(uint32 gasLimit_) external { gasLimit = gasLimit_; }
}
