// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {DistributionWaterfall, IFundingVault} from "../src/DistributionWaterfall.sol";
import {MockERC20} from "../src/mocks/MockERC20.sol";

/// @notice Vault stub recording the repayment callback.
contract VaultRecorder is IFundingVault {
    uint256 public calls;
    uint256 public lastTokenId;
    uint256 public lastPrincipal;
    uint256 public lastYield;

    function onRepayment(uint256 tokenId, uint256 principal, uint256 yieldAmount) external {
        calls++;
        lastTokenId = tokenId;
        lastPrincipal = principal;
        lastYield = yieldAmount;
    }
}

/**
 * @notice Property-based fuzz tests for the distribution waterfall: it splits money,
 *         so conservation and exact splits must hold for EVERY input, not just examples.
 *
 *         Run with: forge test --match-contract WaterfallFuzzTest
 *
 * NOT audit-ready — pre-audit hardening only.
 */
contract WaterfallFuzzTest is Test {
    MockERC20 usdc;
    VaultRecorder vault;
    DistributionWaterfall waterfall;

    address owner = address(this);
    address feeRecipient = makeAddr("feeRecipient");

    function setUp() public {
        usdc = new MockERC20("USD Coin", "USDC");
        vault = new VaultRecorder();
        waterfall = new DistributionWaterfall(owner, usdc, feeRecipient, 50); // 0.5%
        waterfall.setVault(address(vault));
    }

    /// @notice The split is exactly conserved: fee + principal + yield + residual == gross,
    ///         the contract keeps nothing, and each party receives exactly its share.
    function testFuzz_distributionExactConservation(
        uint256 principal,
        uint256 yieldAmount,
        uint16 feeBps,
        uint256 extraResidual
    ) public {
        feeBps = uint16(bound(feeBps, 0, 1_000)); // <= 10%, as the contract enforces
        waterfall.setServicingFee(feeBps);

        // Keep values in a sane band to avoid unrealistic totals overflowing decimals.
        principal = bound(principal, 0, 1_000_000_000e6);
        yieldAmount = bound(yieldAmount, 0, 100_000_000e6);
        extraResidual = bound(extraResidual, 0, 100_000_000e6);

        uint256 owedToVault = principal + yieldAmount;
        // Build gross from the components so the identity is exercisable; fee is charged on gross.
        uint256 gross = extraResidual + owedToVault;
        vm.assume(owedToVault > 0 && gross > 0);
        uint256 fee = (gross * feeBps) / 10_000;
        vm.assume(gross >= fee + owedToVault); // only run valid cases

        uint256 expectedResidual = gross - fee - owedToVault;

        uint256 feeBefore = usdc.balanceOf(feeRecipient);
        uint256 ownerBefore = usdc.balanceOf(address(this));
        uint256 vaultBefore = usdc.balanceOf(address(vault));

        usdc.mint(address(waterfall), gross);
        waterfall.distribute(1, principal, yieldAmount, gross);

        // No dust left behind.
        assertEq(usdc.balanceOf(address(waterfall)), 0, "waterfall kept funds");
        // Exact payouts.
        assertEq(usdc.balanceOf(feeRecipient) - feeBefore, fee, "fee mismatch");
        assertEq(usdc.balanceOf(address(vault)) - vaultBefore, owedToVault, "vault mismatch");
        assertEq(usdc.balanceOf(address(this)) - ownerBefore, expectedResidual, "residual mismatch");
        // Vault told exactly the principal + yield.
        assertEq(vault.lastPrincipal() + vault.lastYield(), owedToVault, "callback mismatch");
    }

    /// @notice The waterfall can never pay out more than it received.
    function testFuzz_neverPaysMoreThanGross(uint256 principal, uint256 yieldAmount, uint16 feeBps) public {
        feeBps = uint16(bound(feeBps, 0, 1_000));
        waterfall.setServicingFee(feeBps);
        principal = bound(principal, 0, 1_000_000_000e6);
        yieldAmount = bound(yieldAmount, 0, 100_000_000e6);

        uint256 owedToVault = principal + yieldAmount;
        vm.assume(owedToVault > 0 && owedToVault < type(uint256).max / 2);
        // Choose gross = the minimum that satisfies the fee identity, then check it works.
        uint256 gross = owedToVault + (owedToVault * feeBps) / 10_000;
        uint256 fee = (gross * feeBps) / 10_000;
        vm.assume(gross >= fee + owedToVault);

        uint256 totalBefore =
            usdc.balanceOf(feeRecipient) + usdc.balanceOf(address(vault)) + usdc.balanceOf(address(this));
        usdc.mint(address(waterfall), gross);
        waterfall.distribute(1, principal, yieldAmount, gross);
        uint256 totalAfter =
            usdc.balanceOf(feeRecipient) + usdc.balanceOf(address(vault)) + usdc.balanceOf(address(this));
        // System total grew by exactly what was minted — nothing created or destroyed.
        assertEq(totalAfter - totalBefore, gross, "value not conserved");
    }

    /// @notice A gross below fee + owed must revert rather than underpay.
    function testFuzz_revertsWhenGrossTooLow(uint256 principal, uint256 yieldAmount) public {
        principal = bound(principal, 1e6, 1_000_000_000e6);
        yieldAmount = bound(yieldAmount, 0, 100_000_000e6);

        uint256 owedToVault = principal + yieldAmount;
        uint256 gross = owedToVault; // fee makes this insufficient
        vm.assume((gross * 50) / 10_000 > 0); // a non-zero fee exists

        usdc.mint(address(waterfall), gross);
        vm.expectRevert("WATERFALL: gross too low");
        waterfall.distribute(1, principal, yieldAmount, gross);
    }
}
