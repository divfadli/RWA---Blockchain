// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {FundingVault} from "../src/FundingVault.sol";
import {MockERC20} from "../src/mocks/MockERC20.sol";

/**
 * @notice Redemption-queue cancellation: an investor who escrowed shares must be able to
 *         withdraw the request and recover the un-filled shares.
 *
 * NOT audit-ready — pre-audit hardening only.
 */
contract WithdrawCancelTest is Test {
    MockERC20 usdc;
    FundingVault vault;

    address owner = address(this);
    address alice = makeAddr("alice");
    address bob = makeAddr("bob");
    address originator = makeAddr("originator");

    function setUp() public {
        usdc = new MockERC20("USD Coin", "USDC");
        vault = new FundingVault(usdc, owner);

        usdc.mint(alice, 100_000e6);
        usdc.mint(bob, 100_000e6);
        vm.prank(alice);
        usdc.approve(address(vault), type(uint256).max);
        vm.prank(bob);
        usdc.approve(address(vault), type(uint256).max);
        vm.prank(alice);
        vault.deposit(100_000e6, alice);
        vm.prank(bob);
        vault.deposit(100_000e6, bob);
    }

    function test_cancelRecoversShares() public {
        uint256 shares = vault.balanceOf(alice);
        vm.prank(alice);
        vault.requestWithdraw(shares);
        assertEq(vault.balanceOf(alice), 0);
        assertEq(vault.totalQueuedShares(), shares);

        vm.prank(alice);
        vault.cancelWithdrawRequest(0);

        assertEq(vault.balanceOf(alice), shares, "shares not recovered");
        assertEq(vault.totalQueuedShares(), 0);
        assertEq(vault.queueLength(), 0, "head did not advance");
    }

    function test_cancelAfterPartialFillRecoversRemainder() public {
        uint256 shares = vault.balanceOf(alice);
        vm.prank(alice);
        vault.requestWithdraw(shares);

        // Deploy most capital so only a sliver is idle, then partially fill.
        vault.deployCapital(1, originator, 195_000e6); // 5k idle
        vault.processWithdrawQueue();

        (,, uint256 remaining, bool cancelled) = vault.requestAt(0);
        assertGt(remaining, 0, "should be partially filled");
        assertLt(remaining, shares, "should have paid some");
        assertFalse(cancelled);

        uint256 balBefore = vault.balanceOf(alice);
        vm.prank(alice);
        vault.cancelWithdrawRequest(0);
        // Only the un-filled remainder comes back.
        assertEq(vault.balanceOf(alice) - balBefore, remaining);
        assertEq(vault.totalQueuedShares(), 0);
    }

    function test_onlyOwnerCanCancelTheirRequest() public {
        uint256 shares = vault.balanceOf(alice);
        vm.prank(alice);
        vault.requestWithdraw(shares);

        vm.prank(bob);
        vm.expectRevert("VAULT: not owner");
        vault.cancelWithdrawRequest(0);
    }

    function test_cannotCancelTwice() public {
        // Queue two requests so cancelling the head still leaves an in-range index (1).
        uint256 aliceShares = vault.balanceOf(alice);
        uint256 bobShares = vault.balanceOf(bob);
        vm.prank(alice);
        vault.requestWithdraw(aliceShares);
        vm.prank(bob);
        vault.requestWithdraw(bobShares);

        vm.prank(alice);
        vault.cancelWithdrawRequest(0); // head advances to 1

        // A second cancel of the same (now out-of-range) index is rejected.
        vm.prank(alice);
        vm.expectRevert("VAULT: bad index");
        vault.cancelWithdrawRequest(0);
    }

    function test_cancelledRequestIsSkippedByProcessor() public {
        // bob queues first (head), alice second.
        uint256 bobShares = vault.balanceOf(bob);
        uint256 aliceShares = vault.balanceOf(alice);
        vm.prank(bob);
        vault.requestWithdraw(bobShares);
        vm.prank(alice);
        vault.requestWithdraw(aliceShares);

        // Free up liquidity so the processor could pay.
        vault.deployCapital(1, originator, 150_000e6); // 50k idle

        // Alice cancels her (second) request; she must not be paid.
        vm.prank(alice);
        vault.cancelWithdrawRequest(1);

        vault.processWithdrawQueue();

        // alice kept her shares; bob got paid.
        assertEq(vault.balanceOf(alice), 100_000e6);
        assertGt(usdc.balanceOf(bob), 0);
    }

    function test_queueCapBlocksNewRequests() public {
        vault.setMaxQueueLength(1);
        uint256 aliceShares = vault.balanceOf(alice);
        uint256 bobShares = vault.balanceOf(bob);

        vm.prank(alice);
        vault.requestWithdraw(aliceShares);

        vm.prank(bob);
        vm.expectRevert("VAULT: queue full");
        vault.requestWithdraw(bobShares);
    }
}
