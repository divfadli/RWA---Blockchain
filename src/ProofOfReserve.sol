// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";

/**
 * @title IProofOfReserveAggregator
 * @notice Chainlink-style aggregator interface (subset of AggregatorV3Interface)
 *         for a Proof-of-Reserve feed.
 */
interface IProofOfReserveAggregator {
    function decimals() external view returns (uint8);

    function latestRoundData()
        external
        view
        returns (uint80 roundId, int256 answer, uint256 startedAt, uint256 updatedAt, uint80 answeredInRound);
}

/**
 * @title ProofOfReserve
 * @notice Onchain Proof-of-Reserve for the receivable pool: an authorized oracle
 *         periodically attests the value of verified offchain assets, and anyone
 *         can check that onchain claims are fully backed.
 *
 * Oracle:   Chainlink Proof of Reserve feed (or a Chainlink Functions job that
 *           verifies an auditor-signed reserve statement).
 * Trigger:  `updateReserves` is called by the reserve updater when a new signed
 *           attestation is available (scheduled, per the PoR cadence).
 *
 * Single responsibility: store the latest attested reserve value and answer
 * backing questions. It does NOT mint, price, or move funds.
 *
 * NOT audit-ready — MVP blueprint template.
 */
contract ProofOfReserve is IProofOfReserveAggregator, Ownable2Step {
    struct Round {
        int256 answer; // attested reserve value, in settlement-token decimals
        uint256 updatedAt; // unix timestamp of the attestation
    }

    /// @notice Address allowed to push reserve updates (oracle forwarder / PoR feed).
    address public updater;

    /// @notice Maximum age (seconds) before an attestation is considered stale.
    uint256 public maxAge;

    uint8 private immutable _decimals;
    uint80 private _roundId;
    Round private _currentRound;

    event ReservesUpdated(uint80 indexed roundId, int256 answer, uint256 updatedAt);
    event UpdaterUpdated(address indexed updater);
    event MaxAgeUpdated(uint256 maxAge);

    modifier onlyUpdater() {
        require(msg.sender == updater, "POR: not updater");
        _;
    }

    constructor(address initialOwner, address updater_, uint8 decimals_, uint256 maxAge_) Ownable(initialOwner) {
        require(initialOwner != address(0), "POR: zero owner");
        require(updater_ != address(0), "POR: zero updater");
        require(maxAge_ > 0, "POR: zero maxAge");
        updater = updater_;
        _decimals = decimals_;
        maxAge = maxAge_;
    }

    /// @notice Push a new auditor/oracle-attested reserve value.
    function updateReserves(int256 reserves_) external onlyUpdater {
        require(reserves_ >= 0, "POR: negative reserves");
        _roundId += 1;
        _currentRound = Round({answer: reserves_, updatedAt: block.timestamp});
        emit ReservesUpdated(_roundId, reserves_, block.timestamp);
    }

    function decimals() external view returns (uint8) {
        return _decimals;
    }

    function latestRoundData()
        external
        view
        returns (uint80 roundId, int256 answer, uint256 startedAt, uint256 updatedAt, uint80 answeredInRound)
    {
        return (_roundId, _currentRound.answer, _currentRound.updatedAt, _currentRound.updatedAt, _roundId);
    }

    /// @notice true when a fresh attestation exists.
    function isFresh() public view returns (bool) {
        // Freshness is a data-health policy window, not a value-bearing quantity.
        // forge-lint: disable-next-line(block-timestamp)
        return _currentRound.updatedAt != 0 && block.timestamp - _currentRound.updatedAt <= maxAge;
    }

    /// @notice Value of the latest attested reserves (0 if none).
    function reserves() public view returns (uint256) {
        // Reserves are only ever stored as a non-negative value (see the sign checks in
        // `updateReserves` / `isFullyBacked`); the guard makes the cast explicit.
        // forge-lint: disable-next-line(unsafe-typecast)
        return _currentRound.answer > 0 ? uint256(_currentRound.answer) : 0;
    }

    /// @notice true when reserves cover the given outstanding claim amount AND the
    ///         attestation is fresh. Use with `token.totalSupply()` or
    ///         `vault.totalAssets()` as the outstanding amount.
    function isFullyBacked(uint256 outstanding) public view returns (bool) {
        if (!isFresh()) return false;
        // The `>= 0` check below proves the signed answer fits uint256 before casting.
        // forge-lint: disable-next-line(unsafe-typecast)
        return _currentRound.answer >= 0 && uint256(_currentRound.answer) >= outstanding;
    }

    /// @notice Coverage ratio in basis points (reserves / outstanding), capped at 100%.
    function coverageBps(uint256 outstanding) external view returns (uint256) {
        if (outstanding == 0) return 10_000;
        uint256 ratio = (reserves() * 10_000) / outstanding;
        return ratio > 10_000 ? 10_000 : ratio;
    }

    // ---- Admin ----

    function setUpdater(address updater_) external onlyOwner {
        require(updater_ != address(0), "POR: zero updater");
        updater = updater_;
        emit UpdaterUpdated(updater_);
    }

    function setMaxAge(uint256 maxAge_) external onlyOwner {
        require(maxAge_ > 0, "POR: zero maxAge");
        maxAge = maxAge_;
        emit MaxAgeUpdated(maxAge_);
    }
}
