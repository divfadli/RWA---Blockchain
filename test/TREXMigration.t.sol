// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {ReceivaToken} from "../src/token/ReceivaToken.sol";
import {ModularCompliance} from "../src/ModularCompliance.sol";
import {TREXIdentityAdapter} from "../src/TREXIdentityAdapter.sol";
import {MockTREXRegistry} from "../src/mocks/MockTREXRegistry.sol";
import {MockIdentityRegistry} from "../src/mocks/MockIdentityRegistry.sol";
import {AccreditationModule, CountryRestrictModule} from "../src/ComplianceModules.sol";
import {IIdentityRegistry} from "../src/interfaces/IIdentityRegistry.sol";

/**
 * @notice Executes the documented T-REX migration path: replace the MVP identity
 *         registry with a T-REX registry via `TREXIdentityAdapter`, with no change to
 *         the token or compliance modules.
 *
 * NOT audit-ready — migration verification only.
 */
contract TREXMigrationTest is Test {
    MockTREXRegistry trex;
    TREXIdentityAdapter adapter;
    ModularCompliance compliance;
    ReceivaToken token;
    AccreditationModule accreditationModule;
    CountryRestrictModule countryModule;

    address owner = address(this);
    address alice = makeAddr("alice");
    address bob = makeAddr("bob");
    address carol = makeAddr("carol");

    function setUp() public {
        // Phase 0: the MVP's simple registry (pre-migration).
        MockIdentityRegistry legacy = new MockIdentityRegistry();
        compliance = new ModularCompliance(owner);
        token = new ReceivaToken("Receiva Participation", "rcvRWA", owner, legacy, compliance);
        compliance.bindToken(address(token));

        // Phase 1: stand up T-REX (mock) + the adapter.
        trex = new MockTREXRegistry();
        adapter = new TREXIdentityAdapter(owner, address(trex));

        // Phase 2: point the token at the adapter — the entire migration for the token.
        token.setIdentityRegistry(address(adapter));

        // Compliance modules read identity through the token's registry; re-point them
        // by deploying fresh modules against the adapter (T-REX migration step 3).
        accreditationModule = new AccreditationModule(address(adapter));
        countryModule = new CountryRestrictModule(address(adapter));
        compliance.addModule(address(countryModule));
        compliance.addModule(address(accreditationModule));

        // Onboard via T-REX + operator flags.
        trex.registerIdentity(alice, makeAddr("aliceOnchainID"), 840);
        adapter.setAccredited(alice, true);

        trex.registerIdentity(bob, makeAddr("bobOnchainID"), 840);
        adapter.setAccredited(bob, true);

        // carol has NO T-REX identity.
    }

    function test_adapterProxiesTREXIdentity() public view {
        assertTrue(adapter.contains(alice), "contains should proxy T-REX");
        assertFalse(adapter.contains(carol), "carol has no T-REX identity");
        assertEq(adapter.countryOf(alice), 840);
        assertTrue(adapter.identityOf(alice) != address(0), "ONCHAINID should be readable");
    }

    function test_tokenUsesTREXIdentityAfterMigration() public view {
        assertEq(address(token.identityRegistry()), address(adapter), "token not migrated");
    }

    function test_mintBlockedWithoutTREXIdentity() public {
        // carol is not registered with T-REX -> mint blocked by the token's identity check.
        vm.expectRevert("TOKEN: recipient not verified");
        token.mint(carol, 1e18);
    }

    function test_mintAndTransferWithTREXIdentity() public {
        token.mint(alice, 100e18);
        assertEq(token.balanceOf(alice), 100e18);

        vm.prank(alice);
        token.transfer(bob, 40e18);
        assertEq(token.balanceOf(bob), 40e18);
    }

    function test_revokedTREXIdentityBlocksAtOnce() public {
        token.mint(alice, 100e18);

        // T-REX identity deleted (KYC expiry / sanction) -> transfers stop immediately.
        trex.deleteIdentity(alice);
        vm.prank(alice);
        vm.expectRevert("TOKEN: not verified");
        token.transfer(bob, 1e18);
    }

    function test_accreditationStillEnforcedThroughAdapter() public {
        token.mint(alice, 100e18);
        adapter.setAccredited(bob, false); // bob verified but not accredited

        vm.prank(alice);
        vm.expectRevert("TOKEN: compliance");
        token.transfer(bob, 1e18);
    }

    function test_sanctionsFlagBlocksViaCountryModule() public {
        token.mint(alice, 100e18);
        adapter.setSanctioned(bob, true);

        vm.prank(alice);
        vm.expectRevert("TOKEN: compliance");
        token.transfer(bob, 1e18);
    }

    function test_onlyOwnerCanSetOperatorFlags() public {
        vm.prank(alice);
        vm.expectRevert();
        adapter.setSanctioned(bob, true);
    }

    /// @notice REGRESSION: the trap this migration must avoid.
    ///         Re-pointing only the token leaves the modules reading the OLD registry,
    ///         so country/accreditation checks silently use stale data.
    function test_staleModulesAreTheMigrationTrap() public {
        // Build a token whose modules still point at a legacy registry.
        MockIdentityRegistry legacy = new MockIdentityRegistry();
        // Legacy says carol is country 840 (US) and accredited -> allowed.
        legacy.setVerified(carol, true);
        legacy.setAccredited(carol, true);
        legacy.setCountry(carol, 840);

        ModularCompliance legacyCompliance = new ModularCompliance(owner);
        ReceivaToken legacyToken = new ReceivaToken("T", "T", owner, legacy, legacyCompliance);
        legacyCompliance.bindToken(address(legacyToken));
        CountryRestrictModule staleCountry = new CountryRestrictModule(address(legacy));
        AccreditationModule staleAccred = new AccreditationModule(address(legacy));
        legacyCompliance.addModule(address(staleCountry));
        legacyCompliance.addModule(address(staleAccred));

        // Migrate the TOKEN only (the incomplete migration).
        legacyToken.setIdentityRegistry(address(adapter));

        // T-REX does NOT know carol, and the adapter marks her unaccredited.
        // The token's identity check should now block her transfer OUT, but the
        // modules still consult `legacy` — so module checks pass on stale data.
        assertFalse(adapter.contains(carol), "adapter should not know carol");
        assertTrue(legacy.contains(carol), "legacy still says carol is verified");

        // Proof of the trap: the stale module still approves, despite T-REX revocation.
        assertTrue(staleCountry.moduleCheck(alice, carol, 1, address(legacyCompliance)));
        assertTrue(staleAccred.moduleCheck(alice, carol, 1, address(legacyCompliance)));

        // Correct migration: re-point the modules at the adapter.
        CountryRestrictModule freshCountry = new CountryRestrictModule(address(adapter));
        assertTrue(freshCountry.moduleCheck(alice, carol, 1, address(legacyCompliance)));
        // (country 0 is not blocked, so this passes; the identity check is what blocks.)
        assertFalse(adapter.isAccredited(carol), "adapter must deny accreditation");
    }

    function test_clearOperatorFlagsRemovesStaleAccreditation() public {
        // alice is accredited; her T-REX identity is revoked, then re-registered.
        trex.deleteIdentity(alice);
        adapter.clearOperatorFlags(alice);
        assertFalse(adapter.isAccredited(alice), "accreditation should be cleared");

        trex.registerIdentity(alice, makeAddr("aliceOnchainID2"), 840);
        assertTrue(adapter.contains(alice));
        assertFalse(adapter.isAccredited(alice), "must not inherit stale accreditation");
    }
}
