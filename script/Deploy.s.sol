// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console2} from "forge-std/Script.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ReceivableRegistry} from "../src/ReceivableRegistry.sol";
import {MaturityKeeper} from "../src/MaturityKeeper.sol";
import {FundingVault} from "../src/FundingVault.sol";
import {ChainlinkAttestor} from "../src/ChainlinkAttestor.sol";
import {DistributionWaterfall} from "../src/DistributionWaterfall.sol";
import {ModularCompliance} from "../src/ModularCompliance.sol";
import {ReceivaToken} from "../src/token/ReceivaToken.sol";
import {ProofOfReserve} from "../src/ProofOfReserve.sol";
import {PriceOracle} from "../src/PriceOracle.sol";
import {CCIPRepaymentReceiver} from "../src/CCIPRepaymentReceiver.sol";
import {
    CountryRestrictModule,
    AccreditationModule,
    TransferLockModule,
    MaxHoldersModule,
    MaxBalanceModule
} from "../src/ComplianceModules.sol";
import {IIdentityRegistry} from "../src/interfaces/IIdentityRegistry.sol";
import {MockIdentityRegistry} from "../src/mocks/MockIdentityRegistry.sol";
import {MockERC20} from "../src/mocks/MockERC20.sol";

/**
 * @title Deploy
 * @notice Foundry deploy script for the RWA MVP.
 *
 * Deploy order: identity -> compliance -> token -> registry -> vault -> attestor -> waterfall.
 * The IdentityRegistry is the T-REX (ERC-3643) / ONCHAINID registry; this repo ships the
 * ModularCompliance aggregator + permissioned token. Point IDENTITY_REGISTRY at the deployed
 * T-REX registry (or a test mock) via env.
 *
 * NOT audit-ready — testnet deployment template only.
 *
 * Usage:
 *   forge script script/Deploy.s.sol --rpc-url $SEPOLIA_RPC_URL --broadcast
 */
contract Deploy is Script {
    struct Deployment {
        address usdc;
        address identityRegistry;
        address compliance;
        address token;
        address attestor;
        address por;
        address registry;
        address keeper;
        address priceOracle;
        address ccipReceiver;
        address vault;
        address waterfall;
    }

    /// @notice Read config from env and broadcast the deployment.
    function run() external virtual {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address usdc = vm.envOr("USDC_ADDRESS", address(0));
        address identityRegistry = vm.envOr("IDENTITY_REGISTRY", address(0));
        bool useMockIdentity = vm.envOr("USE_MOCK_IDENTITY", false);
        bool useMockUsdc = vm.envOr("USE_MOCK_USDC", false);
        address functionsRouter = vm.envOr("CHAINLINK_FUNCTIONS_ROUTER", address(0));
        bytes32 donId = vm.envOr("CHAINLINK_DON_ID", bytes32(0));
        uint64 subId = uint64(vm.envOr("CHAINLINK_SUBSCRIPTION_ID", uint256(0)));

        require(identityRegistry != address(0) || useMockIdentity, "DEPLOY: set IDENTITY_REGISTRY or USE_MOCK_IDENTITY");
        require(usdc != address(0) || useMockUsdc, "DEPLOY: set USDC_ADDRESS or USE_MOCK_USDC");
        requireProductionConfig(functionsRouter, donId);
        // Derive the deployer address from the key: msg.sender is not valid inside a broadcast.
        address deployer = vm.addr(pk);
        vm.startBroadcast(pk);
        Deployment memory d = deploy(deployer, usdc, identityRegistry, functionsRouter, donId, subId);
        vm.stopBroadcast();

        console2.log("MockUsdc (if any):", d.usdc);
        console2.log("IdentityRegistry:", d.identityRegistry);
        console2.log("ModularCompliance:", d.compliance);
        console2.log("ReceivaToken:", d.token);
        console2.log("ChainlinkAttestor:", d.attestor);
        console2.log("ProofOfReserve:", d.por);
        console2.log("ReceivableRegistry:", d.registry);
        console2.log("MaturityKeeper:", d.keeper);
        console2.log("PriceOracle:", d.priceOracle);
        console2.log("CCIPRepaymentReceiver:", d.ccipReceiver);
        console2.log("FundingVault:", d.vault);
        console2.log("DistributionWaterfall:", d.waterfall);
    }

    /// @notice Refuse a live-chain deploy that would make the deployer the Functions router.
    /// @dev On a real network the Functions router is the attestation authority: if it is
    ///      unset the deployer becomes the router, so anyone holding the deployer key could
    ///      mint attestations. Local chains (31337 / foundry) are allowed to do that; any
    ///      other chain must configure the real router and a DON id explicitly.
    function requireProductionConfig(address functionsRouter, bytes32 donId) public view {
        bool isLocal = block.chainid == 31337 || block.chainid == 1337;
        if (isLocal) return;

        require(
            functionsRouter != address(0),
            "DEPLOY: set CHAINLINK_FUNCTIONS_ROUTER (deployer cannot act as the DON on a live chain)"
        );
        require(donId != bytes32(0), "DEPLOY: set CHAINLINK_DON_ID for the target network");
    }

    /// @notice The actual deployment sequence, callable from tests (no broadcast).
    ///         Deploy order: identity -> compliance -> token -> registry -> vault -> attestor -> waterfall.
    function deploy(
        address deployer,
        address usdc,
        address identityRegistry,
        address functionsRouter,
        bytes32 donId,
        uint64 subId
    ) public returns (Deployment memory d) {
        // Settlement token: real USDC, or a mock for local/testnet demos.
        if (usdc == address(0)) {
            usdc = address(new MockERC20("Mock USD Coin", "mUSDC"));
        }

        // 0. Identity registry: the T-REX (ERC-3643) / ONCHAINID registry, or a mock for demos.
        if (identityRegistry == address(0)) {
            identityRegistry = address(new MockIdentityRegistry());
        }

        // The Chainlink Functions router is the fulfillment authority; for local runs the
        // deployer stands in for it so the stack deploys without a network dependency.
        address router = functionsRouter == address(0) ? deployer : functionsRouter;

        // 1. Compliance aggregator (runs the restriction modules on every transfer).
        ModularCompliance compliance = new ModularCompliance(deployer);

        // 2. Permissioned security token (ERC-3643 style), bound to identity + compliance.
        ReceivaToken token = new ReceivaToken(
            "Receiva Participation", "rcvRWA", deployer, IIdentityRegistry(identityRegistry), compliance
        );
        compliance.bindToken(address(token));

        // 3. Oracle attestor: a Chainlink Functions consumer. Only the router can fulfill.
        ChainlinkAttestor attestor = new ChainlinkAttestor(deployer, router, donId, subId);

        // 4. Proof-of-Reserve feed (Chainlink PoR / Functions; updater = deployer until a
        //    DON forwarder is configured on the target network).
        ProofOfReserve por = new ProofOfReserve(deployer, deployer, 6, 2 days);
        token.setReserveOracle(address(por)); // issuance cannot exceed attested reserves

        // 4b. Price oracle (Chainlink Data Feeds) for FX / multi-currency valuation.
        address priceOracle = address(new PriceOracle(deployer, 1 days));

        // 5. Asset registry + maturity keeper (Chainlink Automation trigger).
        ReceivableRegistry registry = new ReceivableRegistry(deployer, address(attestor));
        address keeper = address(new MaturityKeeper(deployer, registry));
        registry.setKeeper(keeper);

        // 6. Funding vault (ERC-4626) on the settlement stablecoin.
        FundingVault vault = new FundingVault(IERC20(usdc), deployer);
        vault.setReserveOracle(address(por)); // lending cannot exceed attested reserves

        // 7. Distribution waterfall, bound to the vault.
        DistributionWaterfall waterfall = new DistributionWaterfall(deployer, IERC20(usdc), deployer, 50); // 0.5% servicing fee
        waterfall.setVault(address(vault));
        vault.setSettlement(address(waterfall)); // allow the waterfall to post repayments

        // 7b. CCIP receiver: accepts cross-chain repayments and drives the waterfall.
        //     Router defaults to the deployer for local/demo runs; set CCIP_ROUTER for testnet.
        address ccipRouter = vm.envOr("CCIP_ROUTER", deployer);
        address ccipReceiver = address(new CCIPRepaymentReceiver(deployer, ccipRouter, address(waterfall), usdc));
        waterfall.setDistributor(ccipReceiver); // let the receiver drive distribution

        // 8. Register restriction modules on the compliance aggregator.
        _registerModules(compliance, identityRegistry);

        d = Deployment({
            usdc: usdc,
            identityRegistry: identityRegistry,
            compliance: address(compliance),
            token: address(token),
            attestor: address(attestor),
            por: address(por),
            registry: address(registry),
            keeper: keeper,
            priceOracle: priceOracle,
            ccipReceiver: ccipReceiver,
            vault: address(vault),
            waterfall: address(waterfall)
        });
    }

    /// @dev Registers the restriction modules. Kept separate to avoid stack-too-deep.
    function _registerModules(ModularCompliance compliance, address identityRegistry) internal {
        compliance.addModule(address(new CountryRestrictModule(identityRegistry)));
        compliance.addModule(address(new AccreditationModule(identityRegistry)));
        compliance.addModule(address(new TransferLockModule()));
        compliance.addModule(address(new MaxHoldersModule(0))); // 0 = unlimited until configured
        compliance.addModule(address(new MaxBalanceModule(0))); // 0 = unlimited until configured
    }
}
