// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {IChainlinkAttestor} from "./interfaces/IChainlinkAttestor.sol";

/**
 * @title ChainlinkAttestor
 * @notice Stores verified offchain attestations (invoice status, debtor
 *         confirmation, repayment) that the ReceivableRegistry consumes.
 *
 * Oracle: Chainlink Functions.
 * Trigger: `requestAttestation` is called on asset onboarding; the DON executes
 * an offchain JS source and returns abi.encode(bool valid, uint256 faceValue,
 * uint64 maturity) to `fulfillRequest`.
 *
 * This MVP keeps the DON callback self-contained (no external Chainlink import)
 * so the project compiles without the Chainlink package. In production, inherit
 * from FunctionsClient / FunctionsRequest and route `requestAttestation` through
 * `_sendRequest` — the storage and callback shape stay the same.
 *
 * NOT audit-ready — MVP blueprint template.
 */
contract ChainlinkAttestor is IChainlinkAttestor, Ownable {
    struct Attestation {
        bool valid;
        uint256 faceValue;
        uint64 maturity;
        uint64 attestedAt;
    }

    bytes32 public donId;
    uint64 public subscriptionId;
    uint32 public gasLimit = 300_000;

    /// @notice Address allowed to fulfill requests (the Chainlink DON forwarder).
    address public donForwarder;

    mapping(bytes32 => Attestation) public attestations; // assetId => attestation
    mapping(bytes32 => bytes32) public pendingRequest; // requestId => assetId
    mapping(bytes32 => uint256) public pendingRequestNonce; // assetId => nonce

    event RequestSent(bytes32 indexed requestId, bytes32 indexed assetId);
    event AttestationStored(bytes32 indexed assetId, uint256 faceValue, uint64 maturity);
    event DonForwarderUpdated(address indexed previousForwarder, address indexed newForwarder);

    modifier onlyForwarder() {
        require(msg.sender == donForwarder, "ATTESTOR: not forwarder");
        _;
    }

    constructor(address initialOwner, address donForwarder_, bytes32 donId_, uint64 subscriptionId_)
        Ownable(initialOwner)
    {
        require(initialOwner != address(0), "ATTESTOR: zero owner");
        require(donForwarder_ != address(0), "ATTESTOR: zero forwarder");
        donForwarder = donForwarder_;
        donId = donId_;
        subscriptionId = subscriptionId_;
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
    /// @dev Placeholder for Chainlink Functions `_sendRequest`; returns a
    ///      deterministic request id here so the flow is testable offchain.
    function requestAttestation(bytes32 assetId, string calldata, string[] calldata)
        external
        onlyOwner
        returns (bytes32 requestId)
    {
        require(assetId != bytes32(0), "ATTESTOR: bad assetId");
        requestId = keccak256(abi.encode(assetId, pendingRequestNonce[assetId]++));
        pendingRequest[requestId] = assetId;
        emit RequestSent(requestId, assetId);
    }

    /// @notice DON callback. Expected response: abi.encode(bool, uint256, uint64).
    function fulfillRequest(bytes32 requestId, bool valid, uint256 faceValue, uint64 maturity) external onlyForwarder {
        bytes32 assetId = pendingRequest[requestId];
        require(assetId != bytes32(0), "ATTESTOR: unknown request");

        attestations[assetId] = Attestation({
            valid: valid,
            faceValue: faceValue,
            maturity: maturity,
            // forge-lint: disable-next-line(unsafe-typecast)
            attestedAt: uint64(block.timestamp) // casting to uint64 is safe: block.timestamp < 2^64
        });

        emit AttestationStored(assetId, faceValue, maturity);
    }

    function setDonForwarder(address forwarder) external onlyOwner {
        require(forwarder != address(0), "ATTESTOR: zero forwarder");
        address previous = donForwarder;
        // forge-lint: disable-next-line(missing-events-access-control)
        donForwarder = forwarder;
        emit DonForwarderUpdated(previous, forwarder);
    }

    function setDonId(bytes32 donId_) external onlyOwner {
        donId = donId_;
    }

    function setGasLimit(uint32 gasLimit_) external onlyOwner {
        gasLimit = gasLimit_;
    }
}
