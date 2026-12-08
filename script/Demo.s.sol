// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {console2} from "forge-std/Script.sol";
import {Deploy} from "./Deploy.s.sol";
import {MockERC20} from "../src/mocks/MockERC20.sol";
import {MockIdentityRegistry} from "../src/mocks/MockIdentityRegistry.sol";
import {MockAttestor} from "../src/mocks/MockAttestor.sol";
import {ReceivableRegistry} from "../src/ReceivableRegistry.sol";
import {FundingVault} from "../src/FundingVault.sol";
import {DistributionWaterfall} from "../src/DistributionWaterfall.sol";
import {ProofOfReserve} from "../src/ProofOfReserve.sol";
import {ReceivaToken} from "../src/token/ReceivaToken.sol";

/**
 * @title Demo
 * @notice One-command end-to-end walkthrough on a local node:
 *         deploy -> onboard -> attest reserves -> mint receivable -> fund vault ->
 *         deploy capital -> debtor repays -> settle.
 *
 * The deployer acts as owner + investor (one key), so the whole flow broadcasts in
 * one go. A MockAttestor stands in for the Chainlink Functions attestor so it runs
 * offline; the deployed ChainlinkAttestor stays wired and is repointed only here.
 *
 * NOT audit-ready — demonstration only.
 *
 * Usage:
 *   anvil --port 8546 &
 *   PRIVATE_KEY=0xac09... forge script script/Demo.s.sol --rpc-url http://127.0.0.1:8546 --broadcast
 */
contract Demo is Deploy {
    uint256 constant FACE_VALUE = 100_000e6; // 100k USDC invoice
    uint256 constant DISCOUNT_BPS = 500; // 5% discount -> 95k funded
    uint256 constant SERVICING_FEE_BPS = 50; // 0.5%

    function run() external override {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address me = vm.addr(pk); // owner + investor in one key
        address originator = makeAddr("originator"); // receives funds only

        vm.startBroadcast(pk);

        // 1. Deploy the full stack (mock USDC + mock identity).
        Deployment memory d = deploy(me, address(0), address(0), me, bytes32(0), 0);
        _log(d);

        // 2. Onboard identities (KYC + accreditation + jurisdiction).
        MockIdentityRegistry identity = MockIdentityRegistry(d.identityRegistry);
        identity.setVerified(me, true);
        identity.setAccredited(me, true);
        identity.setCountry(me, 840);
        identity.setVerified(originator, true);
        identity.setAccredited(originator, true);
        identity.setCountry(originator, 840);

        // 3. Attest reserves so issuance + lending are permitted.
        ProofOfReserve por = ProofOfReserve(d.por);
        por.updateReserves(int256(uint256(1_000_000e6)));

        // 4. Point the registry at a mock attestor, then mint a receivable.
        ReceivableRegistry registry = ReceivableRegistry(d.registry);
        MockAttestor attestor = new MockAttestor();
        registry.setAttestor(address(attestor));

        bytes32 assetId = keccak256("demo-invoice-001");
        uint64 maturity = uint64(block.timestamp + 30 days);
        attestor.set(assetId, true, FACE_VALUE, maturity);
        uint256 tokenId = registry.mintReceivable(originator, assetId, "ipfs://demo-invoice-001", FACE_VALUE, maturity);

        // 5. Investor funds the vault.
        MockERC20 usdc = MockERC20(d.usdc);
        FundingVault vault = FundingVault(d.vault);
        usdc.mint(me, 100_000e6);
        usdc.approve(address(vault), type(uint256).max);
        vault.deposit(100_000e6, me);

        // 6. Vault deploys discounted capital to the originator.
        uint256 principal = FACE_VALUE - (FACE_VALUE * DISCOUNT_BPS) / 10_000; // 95k
        vault.deployCapital(tokenId, originator, principal);

        // 6b. Demonstrate compliance in the token layer: mint participations to the
        //     verified investor, then show an unverified wallet is rejected.
        ReceivaToken token = ReceivaToken(d.token);
        token.mint(me, 100_000e6);

        address unverified = makeAddr("unverified");
        bool blocked = !token.canTransfer(me, unverified, 1e6);

        // 7. Debtor repays through the waterfall.
        uint256 fee = (FACE_VALUE * SERVICING_FEE_BPS) / 10_000; // 500
        uint256 yieldAmount = FACE_VALUE - fee - principal; // 4,500
        DistributionWaterfall waterfall = DistributionWaterfall(d.waterfall);
        usdc.mint(address(waterfall), FACE_VALUE);
        waterfall.distribute(tokenId, principal, yieldAmount, FACE_VALUE);

        // 8. Settle the receivable.
        registry.markSettled(tokenId);

        vm.stopBroadcast();

        // 9. Summary.
        console2.log("");
        console2.log("=== Demo complete ===");
        console2.log("Receivable #", tokenId);
        console2.log("Vault NAV (totalAssets):", vault.totalAssets());
        console2.log("Vault deployed         :", vault.totalDeployed());
        console2.log("Vault free capital     :", vault.freeCapital());
        console2.log("Originator received    :", usdc.balanceOf(originator));
        console2.log("Token supply           :", token.totalSupply());
        console2.log("Unverified transfer blocked:", blocked);
    }

    function _log(Deployment memory d) internal pure {
        console2.log("=== Deployed ===");
        console2.log("USDC (mock)   :", d.usdc);
        console2.log("Vault         :", d.vault);
        console2.log("Registry      :", d.registry);
        console2.log("Waterfall     :", d.waterfall);
        console2.log("ProofOfReserve:", d.por);
        console2.log("Token         :", d.token);
    }
}
