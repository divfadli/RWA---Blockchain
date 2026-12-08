// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {FundingVault} from "../src/FundingVault.sol";
import {ProofOfReserve} from "../src/ProofOfReserve.sol";
import {MockERC20} from "../src/mocks/MockERC20.sol";

contract VaultReserveTest is Test {
    MockERC20 usdc;
    FundingVault vault;
    ProofOfReserve por;

    address owner = address(this);
    address investor = makeAddr("investor");
    address originator = makeAddr("originator");

    uint256 constant TOKEN_ID = 1;
    uint256 constant MAX_AGE = 1 days;

    function setUp() public {
        usdc = new MockERC20("USD Coin", "USDC");
        vault = new FundingVault(usdc, owner);
        por = new ProofOfReserve(owner, owner, 6, MAX_AGE); // this test contract is the updater

        // Investor funds the vault with 100k idle stablecoin.
        usdc.mint(investor, 100_000e6);
        vm.prank(investor);
        usdc.approve(address(vault), type(uint256).max);
        vm.prank(investor);
        vault.deposit(100_000e6, investor);

        // Arm the vault with the reserve oracle.
        vault.setReserveOracle(address(por));
    }

    function test_deployBlockedWithoutReserves() public {
        // No reserves attested yet -> the vault must not lend.
        vm.expectRevert("VAULT: exceeds attested reserves");
        vault.deployCapital(TOKEN_ID, originator, 50_000e6);
    }

    function test_deployAllowedWhenBacked() public {
        por.updateReserves(80_000e6); // attested reserves cover an 80k book

        vault.deployCapital(TOKEN_ID, originator, 50_000e6);
        assertEq(usdc.balanceOf(originator), 50_000e6);
        assertEq(vault.totalDeployed(), 50_000e6);

        // A second draw that keeps the total within reserves is still allowed.
        vault.deployCapital(2, originator, 30_000e6);
        assertEq(vault.totalDeployed(), 80_000e6);
    }

    function test_deployBlockedBeyondReserves() public {
        por.updateReserves(80_000e6);
        vault.deployCapital(TOKEN_ID, originator, 50_000e6);

        // Total would become 100k > 80k attested -> blocked.
        vm.expectRevert("VAULT: exceeds attested reserves");
        vault.deployCapital(2, originator, 50_000e6);
    }

    function test_deployBlockedWhenReservesStale() public {
        por.updateReserves(80_000e6);
        vm.warp(block.timestamp + MAX_AGE + 1); // attestation ages out

        vm.expectRevert("VAULT: exceeds attested reserves");
        vault.deployCapital(TOKEN_ID, originator, 10_000e6);
    }

    function test_clearingOracleRemovesCheck() public {
        vault.setReserveOracle(address(0)); // opt out of the reserve check
        vault.deployCapital(TOKEN_ID, originator, 50_000e6); // no reserves set, still allowed
        assertEq(vault.totalDeployed(), 50_000e6);
    }
}
