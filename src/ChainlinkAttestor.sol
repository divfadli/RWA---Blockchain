// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {FunctionsClient} from "@chainlink/contracts/src/v0.8/functions/v1_3_0/FunctionsClient.sol";
import {FunctionsRequest} from "@chainlink/contracts/src/v0.8/functions/v1_0_0/libraries/FunctionsRequest.sol";
import {IChainlinkAttestor} from "./interfaces/IChainlinkAttestor.sol";

/**
 * @title ChainlinkAttestor
 * @notice Stores verified offchain attestations (invoice status, debtor
 *         confirmation, repayment) that the ReceivableRegistry consumes.
 *
 * Oracle:  Chainlink Functions (v1.3 router).
 * Trigger: `requestAttestation` encodes an inline-JavaScript request and sends it through
 *          the live Functions router; the DON executes the source and delivers
 *          abi.encode(bool valid, uint256 faceValue, uint64 maturity) back to
 *          `_fulfillRequest`, which is reachable **only** through the router
 *          (`handleOracleFulfillment` enforces `msg.sender == router`).
 *
 * The router — not a manually managed forwarder address — is the authorization boundary.
 * `donId` and `subscriptionId` select which DON executes the request and which
 * subscription pays for it; both are owner-controlled so a rotation needs no redeploy.
 *
 * NOT audit-ready — MVP blueprint template.
 */
contract ChainlinkAttestor is IChainlinkAttestor, FunctionsClient, Ownable2Step {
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
    mapping(bytes32 => bytes32) public pendingRequest; // requestId => assetId
    mapping(bytes32 => uint256) public pendingRequestNonce; // assetId => nonce

    /// @dev `RequestSent` is already declared by FunctionsClient; this one carries the assetId.
    event AttestationRequested(bytes32 indexed requestId, bytes32 indexed assetId);
    event AttestationStored(bytes32 indexed assetId, uint256 faceValue, uint64 maturity);
    event DonIdUpdated(bytes32 indexed previousDonId, bytes32 indexed newDonId);
    event SubscriptionIdUpdated(uint64 previousSubscriptionId, uint64 newSubscriptionId);
    event GasLimitUpdated(uint32 previousGasLimit, uint32 newGasLimit);

    constructor(address initialOwner, address router_, bytes32 donId_, uint64 subscriptionId_)
        FunctionsClient(router_)
        Ownable(initialOwner)
    {
        require(initialOwner != address(0), "ATTESTOR: zero owner");
        require(router_ != address(0), "ATTESTOR: zero router");
        donId = donId_;
        subscriptionId = subscriptionId_;
    }

    /// @notice The chain's Chainlink Functions router (the only address that can fulfill).
    function router() external view returns (address) {
        return address(i_functionsRouter);
    }

    function isVerified(bytes32 assetId) external view returns (bool) {
        Attestation memory a = attestations[assetId];
        return a.valid && a.attestedAt > 0;
    }

    function attestation(bytes32 assetId) external view returns (bool valid, uint256 faceValue, uint64 maturity) {
        Attestation memory a = attestations[assetId];
        return (a.valid, a.faceValue, a.maturity);
    }

    /// @notice Kick off an offchain attestation request for an asset.
    /// @param assetId the receivable identifier the attestation will be keyed by
    /// @param source  inline JavaScript executed by the DON
    /// @param args    string arguments handed to `source`
    function requestAttestation(bytes32 assetId, string calldata source, string[] calldata args)
        external
        onlyOwner
        returns (bytes32 requestId)
    {
        require(assetId != bytes32(0), "ATTESTOR: bad assetId");

        FunctionsRequest.Request memory req;
        req.initializeRequestForInlineJavaScript(source);
        if (args.length > 0) req.setArgs(args);

        requestId = _sendRequest(req.encodeCBOR(), subscriptionId, gasLimit, donId);
        pendingRequest[requestId] = assetId;
        // The event reports the request id the router just returned, so it follows that call.
        // forge-lint: disable-next-line(reentrancy-events)
        emit AttestationRequested(requestId, assetId);
    }

    /// @dev DON callback, reachable only via `handleOracleFulfillment` (router-gated).
    ///      Expected response: abi.encode(bool valid, uint256 faceValue, uint64 maturity).
    function _fulfillRequest(bytes32 requestId, bytes memory response, bytes memory err) internal override {
        bytes32 assetId = pendingRequest[requestId];
        require(assetId != bytes32(0), "ATTESTOR: unknown request");
        require(err.length == 0, "ATTESTOR: don error");
        require(response.length == 96, "ATTESTOR: bad response");

        (bool valid, uint256 faceValue, uint64 maturity) = abi.decode(response, (bool, uint256, uint64));

        attestations[assetId] = Attestation({
            valid: valid,
            faceValue: faceValue,
            maturity: maturity,
            // forge-lint: disable-next-line(unsafe-typecast)
            attestedAt: uint64(block.timestamp) // casting to uint64 is safe: block.timestamp < 2^64
        });
        // One live request per asset: replaying the same requestId cannot re-attest.
        delete pendingRequest[requestId];

        emit AttestationStored(assetId, faceValue, maturity);
    }

    function setDonId(bytes32 donId_) external onlyOwner {
        bytes32 previous = donId;
        // forge-lint: disable-next-line(missing-events-access-control)
        donId = donId_;
        emit DonIdUpdated(previous, donId_);
    }

    function setSubscriptionId(uint64 subscriptionId_) external onlyOwner {
        uint64 previous = subscriptionId;
        // forge-lint: disable-next-line(missing-events-access-control)
        subscriptionId = subscriptionId_;
        emit SubscriptionIdUpdated(previous, subscriptionId_);
    }

    function setGasLimit(uint32 gasLimit_) external onlyOwner {
        require(gasLimit_ >= 100_000 && gasLimit_ <= 1_000_000, "ATTESTOR: bad gas limit");
        uint32 previous = gasLimit;
        gasLimit = gasLimit_;
        emit GasLimitUpdated(previous, gasLimit_);
    }
}
