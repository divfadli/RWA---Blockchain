// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {ReceivaToken} from "../src/token/ReceivaToken.sol";
import {ModularCompliance} from "../src/ModularCompliance.sol";
import {
    CountryRestrictModule,
    AccreditationModule,
    TransferLockModule,
    MaxHoldersModule,
    MaxBalanceModule
} from "../src/ComplianceModules.sol";
import {ProofOfReserve} from "../src/ProofOfReserve.sol";
import {MockIdentityRegistry} from "../src/mocks/MockIdentityRegistry.sol";

contract ReceivaTokenTest is Test {
    MockIdentityRegistry registry;
    ModularCompliance compliance;
    ReceivaToken token;
    CountryRestrictModule countryModule;
    AccreditationModule accreditationModule;
    TransferLockModule lockModule;

    address owner = address(this);
    address alice = makeAddr("alice");
    address bob = makeAddr("bob");
    address carol = makeAddr("carol");

    function setUp() public {
        registry = new MockIdentityRegistry();
        compliance = new ModularCompliance(owner);
        token = new ReceivaToken("Receiva Participation", "rcvRWA", owner, registry, compliance);
        compliance.bindToken(address(token));

        countryModule = new CountryRestrictModule(address(registry));
        accreditationModule = new AccreditationModule(address(registry));
        lockModule = new TransferLockModule();
        compliance.addModule(address(countryModule));
        compliance.addModule(address(accreditationModule));
        compliance.addModule(address(lockModule));

        // alice (accredited) is verified; bob is verified but not accredited; carol unverified.
        registry.setVerified(alice, true);
        registry.setAccredited(alice, true);
        registry.setCountry(alice, 840);
        registry.setVerified(bob, true);
        registry.setCountry(bob, 840);
        registry.setCountry(carol, 840);
    }

    function test_mintRequiresVerifiedRecipient() public {
        vm.expectRevert("TOKEN: recipient not verified");
        token.mint(carol, 100e18); // carol not verified -> identity check blocks

        token.mint(alice, 100e18); // alice verified + accredited
        assertEq(token.balanceOf(alice), 100e18);
    }

    function test_transferRequiresIdentityAndAccreditation() public {
        token.mint(alice, 100e18);

        // bob is verified but NOT accredited -> accreditation module blocks.
        vm.prank(alice);
        vm.expectRevert("TOKEN: compliance");
        token.transfer(bob, 10e18);
    }

    function test_transferToUnverifiedReverts() public {
        token.mint(alice, 100e18);
        vm.prank(alice);
        vm.expectRevert("TOKEN: not verified");
        token.transfer(carol, 10e18);
    }

    function test_transferAllowedBetweenVerifiedAccredited() public {
        registry.setAccredited(bob, true);
        token.mint(alice, 100e18);

        vm.prank(alice);
        token.transfer(bob, 10e18);
        assertEq(token.balanceOf(bob), 10e18);
    }

    function test_freezeBlocksTransfers() public {
        registry.setAccredited(bob, true);
        token.mint(alice, 100e18);
        token.freeze(alice, true);

        vm.prank(alice);
        vm.expectRevert("TOKEN: frozen");
        token.transfer(bob, 10e18);
    }

    function test_sanctionsBlockTransfer() public {
        registry.setAccredited(bob, true);
        token.mint(alice, 100e18);
        registry.setSanctioned(bob, true);

        vm.prank(alice);
        vm.expectRevert("TOKEN: compliance");
        token.transfer(bob, 10e18);
    }

    function test_transferLockBlocksEarlyTransfer() public {
        registry.setAccredited(bob, true);
        token.mint(alice, 100e18);
        lockModule.setLock(alice, uint64(block.timestamp + 1 days));

        vm.prank(alice);
        vm.expectRevert("TOKEN: compliance");
        token.transfer(bob, 10e18);

        vm.warp(block.timestamp + 2 days);
        vm.prank(alice);
        token.transfer(bob, 10e18);
        assertEq(token.balanceOf(bob), 10e18);
    }

    function test_forcedTransferRequiresVerifiedRecipient() public {
        token.mint(alice, 100e18);
        vm.expectRevert("TOKEN: recipient not verified");
        token.forcedTransfer(alice, carol, 1e18);

        registry.setAccredited(bob, true);
        token.forcedTransfer(alice, bob, 1e18);
        assertEq(token.balanceOf(bob), 1e18);
    }

    function test_onlyAgentCanMint() public {
        registry.setAccredited(bob, true);

        // Non-agent cannot mint.
        vm.prank(bob);
        vm.expectRevert("TOKEN: not agent");
        token.mint(bob, 1e18);

        // Owner grants alice the agent role; alice can now mint to a verified wallet.
        token.addAgent(alice);
        vm.prank(alice);
        token.mint(bob, 1e18);
        assertEq(token.balanceOf(bob), 1e18);
    }

    function test_maxBalanceModuleCapsConcentration() public {
        MaxBalanceModule maxBal = new MaxBalanceModule(50e18);
        compliance.addModule(address(maxBal));

        token.mint(alice, 40e18);
        assertEq(token.balanceOf(alice), 40e18);

        // 40 + 20 = 60 > 50 cap -> mint blocked at the module.
        vm.expectRevert("TOKEN: compliance");
        token.mint(alice, 20e18);

        // 40 + 10 = 50 -> allowed.
        token.mint(alice, 10e18);
        assertEq(token.balanceOf(alice), 50e18);
    }

    function test_holderCapEnforcedAtMint() public {
        MaxHoldersModule maxHolders = new MaxHoldersModule(1);
        compliance.addModule(address(maxHolders));

        token.mint(alice, 1e18); // alice becomes the one allowed holder
        assertEq(maxHolders.holderCount(), 1);

        // A second distinct holder exceeds the cap -> mint blocked.
        vm.expectRevert("TOKEN: compliance");
        token.mint(bob, 1e18);
    }

    function test_mintBlockedWithoutReservesWhenOracleSet() public {
        ProofOfReserve por = new ProofOfReserve(owner, owner, 18, 1 days);
        token.setReserveOracle(address(por));

        // No reserves attested -> issuance blocked.
        vm.expectRevert("TOKEN: exceeds reserves");
        token.mint(alice, 1e18);
    }

    function test_mintAllowedWithinReserves() public {
        ProofOfReserve por = new ProofOfReserve(owner, owner, 18, 1 days);
        token.setReserveOracle(address(por));
        por.updateReserves(100e18);

        token.mint(alice, 60e18);
        token.mint(alice, 40e18); // total 100 == reserves, still allowed
        assertEq(token.totalSupply(), 100e18);

        // A further mint would exceed reserves -> blocked.
        vm.expectRevert("TOKEN: exceeds reserves");
        token.mint(alice, 1);
    }

    function test_mintBlockedWhenReservesStale() public {
        ProofOfReserve por = new ProofOfReserve(owner, owner, 18, 1 days);
        token.setReserveOracle(address(por));
        por.updateReserves(100e18);

        vm.warp(block.timestamp + 1 days + 1); // attestation ages out
        vm.expectRevert("TOKEN: exceeds reserves");
        token.mint(alice, 1e18);
    }

    // ---- ERC-3643 conformance: partial freeze / recovery / ERC-165 ----

    function test_partialFreezeBlocksOnlyFrozenPortion() public {
        registry.setAccredited(bob, true);
        token.mint(alice, 100e18);
        token.freezePartialTokens(alice, 60e18);

        assertEq(token.transferableBalanceOf(alice), 40e18);

        // Moving 40 (the unfrozen part) is fine.
        vm.prank(alice);
        token.transfer(bob, 40e18);
        assertEq(token.balanceOf(bob), 40e18);
        assertEq(token.transferableBalanceOf(alice), 0);

        // The remaining 60 is frozen.
        vm.prank(alice);
        vm.expectRevert("TOKEN: partially frozen");
        token.transfer(bob, 1e18);
    }

    function test_unfreezePartialTokens() public {
        token.mint(alice, 100e18);
        token.freezePartialTokens(alice, 80e18);
        assertEq(token.transferableBalanceOf(alice), 20e18);

        token.unfreezePartialTokens(alice, 30e18);
        assertEq(token.frozenTokens(alice), 50e18);
        assertEq(token.transferableBalanceOf(alice), 50e18);
    }

    function test_freezePartialCannotExceedBalance() public {
        token.mint(alice, 10e18);
        vm.expectRevert("TOKEN: exceeds balance");
        token.freezePartialTokens(alice, 11e18);
    }

    function test_recoveryMovesFullBalance() public {
        registry.setAccredited(bob, true);
        token.mint(alice, 100e18);
        token.freezePartialTokens(alice, 100e18); // fully locked
        token.freeze(alice, true); // and fully frozen

        address newWallet = makeAddr("newWallet");
        registry.setVerified(newWallet, true);
        registry.setAccredited(newWallet, true);
        registry.setCountry(newWallet, 840);

        vm.prank(owner);
        token.recoveryAddress(alice, newWallet, address(0));

        assertEq(token.balanceOf(alice), 0);
        assertEq(token.balanceOf(newWallet), 100e18);
        assertEq(token.frozenTokens(alice), 0);
        assertFalse(token.frozen(alice));
    }

    function test_recoveryRequiresVerifiedNewWallet() public {
        token.mint(alice, 10e18);
        vm.expectRevert("TOKEN: new wallet not verified");
        token.recoveryAddress(alice, makeAddr("unverified"), address(0));
    }

    function test_supportsERC165() public view {
        assertTrue(token.supportsInterface(0x9d2f9d0b)); // ERC-3643 token id
        assertTrue(token.supportsInterface(0x01ffc9a7)); // IERC165
        assertFalse(token.supportsInterface(0xffffffff));
    }

    function test_canTransferReflectsPartialFreeze() public {
        registry.setAccredited(bob, true);
        token.mint(alice, 100e18);
        token.freezePartialTokens(alice, 90e18);

        assertTrue(token.canTransfer(alice, bob, 10e18));
        assertFalse(token.canTransfer(alice, bob, 11e18));
    }

    function test_partialFreezeAccumulates() public {
        token.mint(alice, 100e18);

        // Successive calls ADD (they do not replace).
        token.freezePartialTokens(alice, 30e18);
        token.freezePartialTokens(alice, 20e18);
        assertEq(token.frozenTokens(alice), 50e18);

        // Accumulating beyond the balance reverts (matches T-REX semantics).
        vm.expectRevert("TOKEN: exceeds balance");
        token.freezePartialTokens(alice, 60e18);
    }

    function test_agentCanBurnFrozenTokens() public {
        token.mint(alice, 100e18);
        token.freezePartialTokens(alice, 100e18); // fully locked
        token.freeze(alice, true); // and fully frozen

        // An agent write-off must succeed despite the freeze.
        token.burn(alice, 100e18);
        assertEq(token.balanceOf(alice), 0);
        assertEq(token.totalSupply(), 0);
    }

    function test_burnKeepsFreezeLedgerConsistent() public {
        token.mint(alice, 100e18);
        token.freezePartialTokens(alice, 100e18);

        // Burn only part of the frozen balance: the ledger must clamp, never exceed balance.
        token.burn(alice, 60e18);
        assertEq(token.balanceOf(alice), 40e18);
        assertEq(token.frozenTokens(alice), 40e18); // clamped to the remaining balance
        assertLe(token.frozenTokens(alice), token.balanceOf(alice));
    }

    function test_forcedTransferSeizesFrozenTokens() public {
        registry.setAccredited(bob, true);
        token.mint(alice, 100e18);
        token.freezePartialTokens(alice, 100e18);

        // The regulator can seize despite the partial freeze.
        vm.prank(owner);
        token.forcedTransfer(alice, bob, 60e18);
        assertEq(token.balanceOf(bob), 60e18);
        assertEq(token.balanceOf(alice), 40e18);
        // Ledger stays consistent: frozen amount cannot exceed the remaining balance.
        assertLe(token.frozenTokens(alice), token.balanceOf(alice));
    }

    function test_forcedTransferStillRequiresVerifiedRecipient() public {
        token.mint(alice, 100e18);
        vm.expectRevert("TOKEN: recipient not verified");
        token.forcedTransfer(alice, carol, 1e18);
    }
}
