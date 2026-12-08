// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {IChainlinkAggregator} from "./interfaces/IChainlinkAggregator.sol";

/**
 * @title PriceOracle
 * @notice Converts amounts between currency pairs using Chainlink Data Feeds, so
 *         multi-currency receivables can be valued in the settlement currency.
 *
 * Oracle:  Chainlink Data Feeds (continuous).
 * Trigger: every `convert` / `rate` read calls the feed's `latestRoundData`; a stale
 *          or non-positive answer reverts rather than silently returning a bad rate.
 *
 * Single responsibility: FX/price conversion. It does NOT hold funds or custody assets.
 *
 * NOT audit-ready — MVP blueprint template.
 */
contract PriceOracle is Ownable2Step {
    struct Feed {
        IChainlinkAggregator aggregator;
        uint8 decimals;
    }

    /// @notice Fee/price staleness window (seconds). Older answers are rejected.
    uint256 public maxAge;

    /// @notice base currency => quote currency => feed (quote units per 1 base).
    mapping(bytes32 => mapping(bytes32 => Feed)) private _feeds;

    event FeedSet(bytes32 indexed base, bytes32 indexed quote, address aggregator, uint8 decimals);
    event FeedCleared(bytes32 indexed base, bytes32 indexed quote);
    event MaxAgeUpdated(uint256 maxAge);

    constructor(address initialOwner, uint256 maxAge_) Ownable(initialOwner) {
        require(maxAge_ > 0, "PRICE: zero maxAge");
        maxAge = maxAge_;
    }

    /// @notice Register a Data Feed for a currency pair. `base`/`quote` are currency
    ///         codes (e.g. bytes32("EUR"), bytes32("USD")). The feed must return how
    ///         many `quote` units equal 1 `base` unit, scaled by its own decimals.
    function setFeed(bytes32 base, bytes32 quote, address aggregator) external onlyOwner {
        require(base != quote, "PRICE: same currency");
        require(aggregator != address(0), "PRICE: zero aggregator");
        uint8 dec = IChainlinkAggregator(aggregator).decimals();
        _feeds[base][quote] = Feed({aggregator: IChainlinkAggregator(aggregator), decimals: dec});
        emit FeedSet(base, quote, aggregator, dec);
    }

    /// @notice Return the price of 1 `base` in `quote`, scaled by `scale` (e.g. 1e18).
    /// @dev Tries the direct feed, then the inverse feed. Reverts if neither exists,
    ///      the answer is non-positive, or the answer is stale.
    function rate(bytes32 base, bytes32 quote, uint256 scale) public view returns (uint256) {
        if (base == quote) return scale;

        if (address(_feeds[base][quote].aggregator) != address(0)) {
            return _read(_feeds[base][quote], scale);
        }
        if (address(_feeds[quote][base].aggregator) != address(0)) {
            uint256 inv = _read(_feeds[quote][base], scale);
            require(inv > 0, "PRICE: bad inverse");
            return (scale * scale) / inv;
        }
        revert("PRICE: no feed");
    }

    /// @notice Convert an `amount` of `base` into `quote`, preserving the token's
    ///         decimals. Assumes both currencies use the same token decimals.
    function convert(uint256 amount, bytes32 base, bytes32 quote) external view returns (uint256) {
        if (base == quote) return amount;
        uint256 r = rate(base, quote, 1e18);
        return (amount * r) / 1e18;
    }

    function feedOf(bytes32 base, bytes32 quote) external view returns (address aggregator, uint8 decimals) {
        Feed memory f = _feeds[base][quote];
        aggregator = address(f.aggregator);
        decimals = f.decimals;
    }

    function _read(Feed storage feed, uint256 scale) internal view returns (uint256) {
        // forge-lint: disable-next-line(unused-return)
        (, int256 answer,, uint256 updatedAt,) = feed.aggregator.latestRoundData();
        require(answer > 0, "PRICE: non-positive");
        // Staleness is a feed-health policy window, not a value-bearing quantity.
        // forge-lint: disable-next-line(block-timestamp)
        require(updatedAt != 0 && block.timestamp - updatedAt <= maxAge, "PRICE: stale");
        // Normalise the feed's own decimals up to `scale`. `answer > 0` above proves the
        // signed value fits the unsigned domain before the cast.
        // forge-lint: disable-next-line(unsafe-typecast)
        return (uint256(answer) * scale) / (10 ** feed.decimals);
    }

    function setMaxAge(uint256 maxAge_) external onlyOwner {
        require(maxAge_ > 0, "PRICE: zero maxAge");
        maxAge = maxAge_;
        emit MaxAgeUpdated(maxAge_);
    }

    /// @notice Remove a feed for a currency pair.
    function clearFeed(bytes32 base, bytes32 quote) external onlyOwner {
        delete _feeds[base][quote];
        emit FeedCleared(base, quote);
    }
}
