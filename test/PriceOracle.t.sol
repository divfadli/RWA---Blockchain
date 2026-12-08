// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {PriceOracle} from "../src/PriceOracle.sol";
import {MockAggregator} from "../src/mocks/MockAggregator.sol";

contract PriceOracleTest is Test {
    PriceOracle oracle;
    MockAggregator eurUsd;

    bytes32 constant EUR = bytes32("EUR");
    bytes32 constant USD = bytes32("USD");
    bytes32 constant GBP = bytes32("GBP");

    uint256 constant MAX_AGE = 1 hours;

    function setUp() public {
        oracle = new PriceOracle(address(this), MAX_AGE);
        // EUR/USD = 1.10, 8 decimals (like a real Chainlink FX feed).
        eurUsd = new MockAggregator(8, 1.1e8);
        oracle.setFeed(EUR, USD, address(eurUsd));
    }

    function test_directRate() public view {
        assertEq(oracle.rate(EUR, USD, 1e18), 1.1e18);
    }

    function test_sameCurrencyIsIdentity() public view {
        assertEq(oracle.rate(USD, USD, 1e18), 1e18);
    }

    function test_inverseRate() public view {
        // USD -> EUR uses the inverse of EUR/USD (~0.909).
        uint256 price = 1.1e18;
        uint256 expected = (1e18 * 1e18) / price;
        assertApproxEqAbs(oracle.rate(USD, EUR, 1e18), expected, 1);
    }

    function test_convertAmount() public view {
        // 1000 EUR (6-decimals) -> USD.
        uint256 usd = oracle.convert(1000e6, EUR, USD);
        assertEq(usd, 1100e6);
    }

    function test_convertInverse() public view {
        // 1100 USD -> EUR.
        uint256 eur = oracle.convert(1100e6, USD, EUR);
        assertApproxEqAbs(eur, 1000e6, 1e6);
    }

    function test_revertsWithoutFeed() public {
        vm.expectRevert("PRICE: no feed");
        oracle.rate(GBP, USD, 1e18);
    }

    function test_revertsWhenStale() public {
        vm.warp(block.timestamp + MAX_AGE + 1);
        vm.expectRevert("PRICE: stale");
        oracle.rate(EUR, USD, 1e18);
    }

    function test_revertsWhenNonPositive() public {
        eurUsd.setAnswer(0);
        vm.expectRevert("PRICE: non-positive");
        oracle.rate(EUR, USD, 1e18);
    }

    function test_revertsSameCurrencyFeed() public {
        vm.expectRevert("PRICE: same currency");
        oracle.setFeed(USD, USD, address(eurUsd));
    }

    function test_onlyOwnerCanSetFeed() public {
        MockAggregator gbpUsd = new MockAggregator(8, 1.25e8);
        vm.prank(makeAddr("stranger"));
        vm.expectRevert();
        oracle.setFeed(GBP, USD, address(gbpUsd));
    }

    function test_feedNormalisationAcrossDecimals() public {
        // An 18-decimal feed should normalise the same way.
        MockAggregator jpyUsd = new MockAggregator(18, 0.0067e18);
        oracle.setFeed(bytes32("JPY"), USD, address(jpyUsd));
        assertEq(oracle.rate(bytes32("JPY"), USD, 1e18), 0.0067e18);
    }
}
