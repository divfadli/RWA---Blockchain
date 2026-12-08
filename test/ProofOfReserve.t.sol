// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {ProofOfReserve} from "../src/ProofOfReserve.sol";

contract ProofOfReserveTest is Test {
    ProofOfReserve por;

    address owner = address(this);
    address updater = makeAddr("updater");
    uint8 constant DECIMALS = 6;
    uint256 constant MAX_AGE = 1 days;

    function setUp() public {
        por = new ProofOfReserve(owner, updater, DECIMALS, MAX_AGE);
    }

    function test_initialStateNotFresh() public view {
        assertFalse(por.isFresh());
        assertEq(por.reserves(), 0);
        (, int256 answer,, uint256 updatedAt,) = por.latestRoundData();
        assertEq(answer, 0);
        assertEq(updatedAt, 0);
    }

    function test_onlyUpdaterCanUpdate() public {
        vm.prank(makeAddr("stranger"));
        vm.expectRevert("POR: not updater");
        por.updateReserves(1_000_000e6);
    }

    function test_updateAndFreshness() public {
        vm.prank(updater);
        por.updateReserves(1_000_000e6);

        assertTrue(por.isFresh());
        assertEq(por.reserves(), 1_000_000e6);

        // Ages out after maxAge.
        vm.warp(block.timestamp + MAX_AGE + 1);
        assertFalse(por.isFresh());
    }

    function test_fullyBackedWhenCoveredAndFresh() public {
        vm.prank(updater);
        por.updateReserves(1_000_000e6);

        assertTrue(por.isFullyBacked(900_000e6));
        assertTrue(por.isFullyBacked(1_000_000e6));
        assertFalse(por.isFullyBacked(1_000_001e6));
    }

    function test_notBackedWhenStale() public {
        vm.prank(updater);
        por.updateReserves(1_000_000e6);
        vm.warp(block.timestamp + MAX_AGE + 1);

        assertFalse(por.isFullyBacked(900_000e6)); // reserves exist but attestation is stale
    }

    function test_coverageBps() public {
        vm.prank(updater);
        por.updateReserves(1_000_000e6);

        assertEq(por.coverageBps(1_000_000e6), 10_000); // 100%
        assertEq(por.coverageBps(2_000_000e6), 5_000); // 50%
        assertEq(por.coverageBps(500_000e6), 10_000); // capped at 100%
        assertEq(por.coverageBps(0), 10_000);
    }

    function test_rejectsNegativeReserves() public {
        vm.prank(updater);
        vm.expectRevert("POR: negative reserves");
        por.updateReserves(-1);
    }

    function test_adminUpdaters() public {
        address newUpdater = makeAddr("newUpdater");
        por.setUpdater(newUpdater);

        vm.prank(updater);
        vm.expectRevert("POR: not updater");
        por.updateReserves(1);

        vm.prank(newUpdater);
        por.updateReserves(1);
        assertEq(por.reserves(), 1);

        por.setMaxAge(2 days);
        assertEq(por.maxAge(), 2 days);
    }
}
