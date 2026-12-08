// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/**
 * @title IChainlinkAggregator
 * @notice Minimal subset of Chainlink's `AggregatorV3Interface`, used for Data Feeds
 *         (FX rates, ETH/USD, benchmark rates). Matches the real interface so a
 *         production feed address can be substituted directly.
 */
interface IChainlinkAggregator {
    function decimals() external view returns (uint8);

    function description() external view returns (string memory);

    function latestRoundData()
        external
        view
        returns (uint80 roundId, int256 answer, uint256 startedAt, uint256 updatedAt, uint80 answeredInRound);
}
