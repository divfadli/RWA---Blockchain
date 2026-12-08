// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {FundingVault} from "../src/FundingVault.sol";
import {MockERC20} from "../src/mocks/MockERC20.sol";

contract FirstLossTest is Test {
    MockERC20 usdc;
    FundingVault vault;

    address owner = address(this);
    address investor = makeAddr("investor");
    address insurer = makeAddr("insurer");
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

    function _fundReserve(uint256 amount) internal {
        usdc.mint(insurer, amount);
        vm.prank(insurer);
        usdc.approve(address(vault), amount);
        vm.prank(insurer);
        vault.fundFirstLoss(amount);
    }

    function test_reserveExcludedFromNavAndFreeCapital() public {
        _fundReserve(10_000e6);

        assertEq(vault.firstLossReserve(), 10_000e6);
        assertEq(vault.totalAssets(), 100_000e6, "reserve must not inflate NAV");
        assertEq(vault.freeCapital(), 100_000e6, "reserve must not be deployable");
    }

    function test_reserveAbsorbsDefaultFully() public {
        _fundReserve(10_000e6);
        vault.deployCapital(1, originator, 95_000e6);
        assertEq(vault.totalAssets(), 100_000e6);

        // A 5k default is fully absorbed by the 10k reserve: NAV unchanged.
        // Simulate a partial loss by first shrinking the deployed capital.
        vault.onRepayment(1, 90_000e6, 0); // 95k deployed -> 5k remains at risk
        assertEq(vault.deployedCapital(1), 5_000e6);

        uint256 navBefore = vault.totalAssets();
        vault.recordDefault(1);

        assertEq(vault.firstLossReserve(), 5_000e6, "reserve absorbed 5k");
        assertEq(vault.totalAssets(), navBefore, "senior NAV protected");
    }

    function test_reserveAbsorbsPartialDefault() public {
        _fundReserve(10_000e6);
        vault.deployCapital(1, originator, 95_000e6);

        // Full 95k loss: 10k absorbed by reserve, 85k socializes to senior.
        vault.recordDefault(1);

        assertEq(vault.firstLossReserve(), 0, "reserve fully consumed");
        assertEq(vault.totalDeployed(), 0);
        // Assets = 15k idle (5k leftover senior + 10k freed reserve).
        assertEq(vault.totalAssets(), 15_000e6);
    }

    function test_noReserveDefaultSocializesFully() public {
        vault.deployCapital(1, originator, 95_000e6);
        vault.recordDefault(1);
        assertEq(vault.firstLossReserve(), 0);
        assertEq(vault.totalAssets(), 5_000e6, "5k undeployed remainder");
    }

    function test_ownerCanWithdrawIdleReserve() public {
        _fundReserve(10_000e6);
        vault.withdrawFirstLoss(insurer, 4_000e6);
        assertEq(usdc.balanceOf(insurer), 4_000e6);
        assertEq(vault.firstLossReserve(), 6_000e6);
    }

    function test_cannotWithdrawMoreThanReserve() public {
        _fundReserve(10_000e6);
        vm.expectRevert("VAULT: exceeds reserve");
        vault.withdrawFirstLoss(insurer, 11_000e6);
    }

    function test_nonOwnerCannotWithdrawReserve() public {
        _fundReserve(10_000e6);
        vm.prank(insurer);
        vm.expectRevert();
        vault.withdrawFirstLoss(insurer, 1_000e6);
    }

    function test_cannotDeployIntoReserve() public {
        _fundReserve(10_000e6);
        // Deployable capital is 100k, not 110k.
        vault.deployCapital(1, originator, 100_000e6);
        assertEq(vault.freeCapital(), 0);
        assertEq(vault.deployedCapital(1), 100_000e6);
        assertEq(vault.firstLossReserve(), 10_000e6, "reserve untouched by deployment");
    }
}
