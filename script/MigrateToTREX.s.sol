// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console2} from "forge-std/Script.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

import {ReceivaToken} from "../src/token/ReceivaToken.sol";
import {ModularCompliance} from "../src/ModularCompliance.sol";
import {TREXIdentityAdapter} from "../src/TREXIdentityAdapter.sol";
import {
    CountryRestrictModule,
    AccreditationModule,
    TransferLockModule,
    MaxHoldersModule,
    MaxBalanceModule
} from "../src/ComplianceModules.sol";

/**
 * @title MigrateToTREX
 * @notice Executes the documented T-REX migration against a LIVE deployment.
 *
 * Steps (see docs/ERC3643-CONFORMANCE.md):
 *   1. deploy TREXIdentityAdapter(owner, TREX_REGISTRY)
 *   2. token.setIdentityRegistry(adapter)
 *   3. deploy FRESH restriction modules bound to the adapter and register them
 *      (the CRITICAL step — existing modules hold an immutable reference to the old
 *       registry and would silently keep checking stale data)
 *   4. (optional) re-publish nothing — the token already advertises ERC-165
 *
 * Requires env:
 *   PRIVATE_KEY        must be the OWNER of the token + compliance
 *   TREX_REGISTRY      deployed Tokeny T-REX IdentityRegistry address
 *   TOKEN_ADDRESS      the existing ReceivaToken
 *   COMPLIANCE_ADDRESS the existing ModularCompliance
 *
 * NOT audit-ready — migration helper only.
 *
 * Usage:
 *   forge script script/MigrateToTREX.s.sol --rpc-url $SEPOLIA_RPC_URL --broadcast
 */
contract MigrateToTREX is Script {
    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address trexRegistry = vm.envAddress("TREX_REGISTRY");
        address tokenAddr = vm.envAddress("TOKEN_ADDRESS");
        address complianceAddr = vm.envAddress("COMPLIANCE_ADDRESS");

        address deployer = vm.addr(pk);

        // Preflight: the caller must own both contracts, or every step reverts.
        require(Ownable(tokenAddr).owner() == deployer, "MIGRATE: caller is not token owner");
        require(Ownable(complianceAddr).owner() == deployer, "MIGRATE: caller is not compliance owner");

        ReceivaToken token = ReceivaToken(tokenAddr);
        ModularCompliance compliance = ModularCompliance(complianceAddr);

        // Refuse to re-point a token that already uses this adapter (idempotence guard).
        require(address(token.identityRegistry()) != trexRegistry, "MIGRATE: token already points at this registry");

        console2.log("Current identity registry:", address(token.identityRegistry()));
        console2.log("Target T-REX registry     :", trexRegistry);

        vm.startBroadcast(pk);

        // ---- 1. Adapter ----
        TREXIdentityAdapter adapter = new TREXIdentityAdapter(deployer, trexRegistry);
        console2.log("TREXIdentityAdapter:", address(adapter));

        // ---- 2. Re-point the token ----
        token.setIdentityRegistry(address(adapter));

        // ---- 3. Re-deploy modules against the ADAPTER (the critical step) ----
        // The old modules still point at the previous registry. Leaving them registered
        // means country/accreditation checks evaluate stale data with NO revert.
        CountryRestrictModule countryModule = new CountryRestrictModule(address(adapter));
        AccreditationModule accreditationModule = new AccreditationModule(address(adapter));
        TransferLockModule lockModule = new TransferLockModule();
        MaxHoldersModule maxHoldersModule = new MaxHoldersModule(0);
        MaxBalanceModule maxBalanceModule = new MaxBalanceModule(0);

        // Register the replacements FIRST so there is never a window with no checks.
        compliance.addModule(address(countryModule));
        compliance.addModule(address(accreditationModule));
        compliance.addModule(address(lockModule));
        compliance.addModule(address(maxHoldersModule));
        compliance.addModule(address(maxBalanceModule));

        // ---- 4. Retire the OLD modules ----
        // Snapshot the module list BEFORE adding, passed in via env so this is explicit
        // and auditable rather than guessed at runtime.
        address[] memory retired = _oldModules();
        for (uint256 i = 0; i < retired.length; i++) {
            if (compliance.isModule(retired[i])) {
                compliance.removeModule(retired[i]);
                console2.log("Removed stale module:", retired[i]);
            }
        }

        vm.stopBroadcast();

        console2.log("");
        console2.log("=== Migration complete ===");
        console2.log("Adapter (token now reads):", address(adapter));
        console2.log("Live modules remaining   :", compliance.modulesLength());
        console2.log("");
        console2.log("NEXT - pick ONE accreditation source on the adapter:");
        console2.log("  onchain:  adapter.setAccreditationClaim(trustedIssuer, ACCREDITED_TOPIC)");
        console2.log("  operator: adapter.setOperatorAccreditation(true)");
        console2.log("            adapter.setOperatorAccredited(addr,true)");
        console2.log("  sanctions always: adapter.setSanctioned(addr,true)");
    }

    /// @dev Comma-separated addresses in OLD_MODULES (may be empty). Explicit rather
    ///      than inferred: retiring the wrong module would remove a live restriction.
    function _oldModules() internal view returns (address[] memory) {
        string memory raw = vm.envOr("OLD_MODULES", string(""));
        if (bytes(raw).length == 0) return new address[](0);
        string[] memory parts = vm.split(raw, ",");
        address[] memory out = new address[](parts.length);
        uint256 n;
        for (uint256 i = 0; i < parts.length; i++) {
            if (bytes(parts[i]).length == 0) continue;
            out[n++] = vm.parseAddress(parts[i]);
        }
        assembly {
            mstore(out, n)
        }
        return out;
    }
}
