// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {
    CountryRestrictModule,
    AccreditationModule,
    TransferLockModule,
    MaxHoldersModule
} from "../src/ComplianceModules.sol";
import {MockIdentityRegistry} from "../src/mocks/MockIdentityRegistry.sol";

contract ComplianceModuleTest is Test {
    MockIdentityRegistry registry;
    CountryRestrictModule countryModule;
    AccreditationModule accreditationModule;
    TransferLockModule lockModule;
    MaxHoldersModule maxHoldersModule;

    address compliance = makeAddr("compliance");
    address alice = makeAddr("alice");
    address bob = makeAddr("bob");

    function setUp() public {
        registry = new MockIdentityRegistry();
        countryModule = new CountryRestrictModule(address(registry));
        accreditationModule = new AccreditationModule(address(registry));
        lockModule = new TransferLockModule();
    }

    function test_countryRestrictBlocksSanctioned() public {
        registry.setSanctioned(bob, true);
        assertFalse(countryModule.moduleCheck(alice, bob, 1, compliance));
    }

    function test_countryRestrictBlocksDisallowedCountry() public {
        registry.setCountry(bob, 364); // IR (example)
        countryModule.setCountryBlocked(364, true);
        assertFalse(countryModule.moduleCheck(alice, bob, 1, compliance));
    }

    function test_countryRestrictAllowsClean() public {
        registry.setCountry(bob, 840); // US
        assertTrue(countryModule.moduleCheck(alice, bob, 1, compliance));
    }

    function test_accreditationBlocksNonAccredited() public {
        registry.setVerified(bob, true);
        registry.setAccredited(bob, false);
        assertFalse(accreditationModule.moduleCheck(alice, bob, 1, compliance));
    }

    function test_accreditationAllowsAccredited() public {
        registry.setVerified(bob, true);
        registry.setAccredited(bob, true);
        assertTrue(accreditationModule.moduleCheck(alice, bob, 1, compliance));
    }

    function test_transferLockBlocksBeforeUnlock() public {
        lockModule.setLock(alice, uint64(block.timestamp + 1 days));
        assertFalse(lockModule.moduleCheck(alice, bob, 1, compliance));
        vm.warp(block.timestamp + 2 days);
        assertTrue(lockModule.moduleCheck(alice, bob, 1, compliance));
    }

    function test_maxHoldersBlocksNewHolderAtCap() public {
        maxHoldersModule = new MaxHoldersModule(1);

        // First mint to a new holder is allowed (count 0 < 1).
        assertTrue(maxHoldersModule.moduleCheck(address(0), alice, 100, compliance));
        maxHoldersModule.moduleMintAction(alice, 100);
        assertEq(maxHoldersModule.holderCount(), 1);

        // Second, distinct holder would exceed the cap -> blocked.
        assertFalse(maxHoldersModule.moduleCheck(address(0), bob, 100, compliance));
    }

    function test_maxHoldersAllowsAdditionalMintToExistingHolder() public {
        maxHoldersModule = new MaxHoldersModule(1);
        maxHoldersModule.moduleMintAction(alice, 100);

        // Minting more to alice (already a holder) does not add a holder -> allowed.
        assertTrue(maxHoldersModule.moduleCheck(address(0), alice, 100, compliance));
        maxHoldersModule.moduleMintAction(alice, 100);
        assertEq(maxHoldersModule.holderCount(), 1);
    }

    function test_maxHoldersFreesSlotOnFullExit() public {
        maxHoldersModule = new MaxHoldersModule(1);
        maxHoldersModule.moduleMintAction(alice, 100);

        // alice transfers everything to bob: alice leaves, bob joins -> still 1 holder.
        maxHoldersModule.moduleTransferAction(alice, bob, 100);
        assertEq(maxHoldersModule.holderCount(), 1);
        assertEq(maxHoldersModule.shadowBalance(alice), 0);

        // alice re-entering is a new holder and would exceed the cap.
        assertFalse(maxHoldersModule.moduleCheck(address(0), alice, 100, compliance));
    }

    function test_maxHoldersZeroMeansUnlimited() public {
        maxHoldersModule = new MaxHoldersModule(0);
        assertTrue(maxHoldersModule.moduleCheck(address(0), bob, 100, compliance));
    }
}
