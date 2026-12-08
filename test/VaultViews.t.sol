// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {FundingVault} from "../src/FundingVault.sol";
import {MockERC20} from "../src/mocks/MockERC20.sol";

/**
 * @notice ERC-4626 view conformance: the `max*` functions must never overstate what a
 *         call actually achieves. While capital is deployed, withdrawals are capped at
 *         the idle balance, so `maxWithdraw`/`maxRedeem` must reflect that.
 *
 * NOT audit-ready — pre-audit hardening only.
 */
contract VaultViewsTest is Test {
    MockERC20 usdc;
    FundingVault vault;

    address owner = address(this);
    address investor = makeAddr("investor");
    address originator = makeAddr("originator");

    function setUp() public {
        usdc = new MockERC20("USD Coin", "USDC");
        vault = new FundingVault(usdc, owner);

        usdc.mint(investor, 100_000e6);
        vm.prank(investor);
        usdc.approve(address(vault), type(uint256).max);
        vm.prank(investor);
        vault.deposit(100_000e6, investor);
    }

    function test_maxWithdrawCappedByIdleWhenCapitalDeployed() public {
        vault.deployCapital(1, originator, 95_000e6); // leaves 5k idle
        assertEq(vault.freeCapital(), 5_000e6);

        // The investor's balance-based claim is 100k, but only 5k can leave immediately.
        assertEq(vault.maxWithdraw(investor), 5_000e6);
        assertEq(vault.maxRedeem(investor), vault.convertToShares(5_000e6));
    }

    function test_maxWithdrawIsAccurate() public {
        vault.deployCapital(1, originator, 95_000e6);

        // maxWithdraw must be exactly achievable.
        uint256 m = vault.maxWithdraw(investor);
        vm.prank(investor);
        vault.withdraw(m, investor, investor);
        assertEq(vault.freeCapital(), 0);
    }

    function test_maxWithdrawExceedsIsImpossible() public {
        vault.deployCapital(1, originator, 95_000e6);

        // One unit beyond maxWithdraw must revert — proving the view is not overstated.
        uint256 over = vault.maxWithdraw(investor) + 1;
        vm.prank(investor);
        vm.expectRevert();
        vault.withdraw(over, investor, investor);
    }

    function test_maxWithdrawFullWhenNothingDeployed() public view {
        assertEq(vault.maxWithdraw(investor), 100_000e6);
        assertEq(vault.maxRedeem(investor), vault.balanceOf(investor));
    }

    function test_maxRedeemIsAccurate() public {
        vault.deployCapital(1, originator, 95_000e6);

        uint256 shares = vault.maxRedeem(investor);
        vm.prank(investor);
        vault.redeem(shares, investor, investor);
        // After redeeming the max, all idle capital is gone.
        assertEq(vault.freeCapital(), 0);
    }

    function test_reserveIsNotWithdrawable() public {
        // First-loss reserve must not be reachable by a share holder.
        usdc.mint(address(this), 10_000e6);
        usdc.approve(address(vault), 10_000e6);
        vault.fundFirstLoss(10_000e6);

        // Investor's max withdraw excludes the reserve.
        assertEq(vault.maxWithdraw(investor), 100_000e6);
        assertLe(vault.maxWithdraw(investor), vault.totalAssets());
    }
}
