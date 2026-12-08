// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {Deploy} from "../script/Deploy.s.sol";
import {ReceivaToken} from "../src/token/ReceivaToken.sol";
import {ModularCompliance} from "../src/ModularCompliance.sol";
import {FundingVault} from "../src/FundingVault.sol";
import {ProofOfReserve} from "../src/ProofOfReserve.sol";
import {ReceivableRegistry} from "../src/ReceivableRegistry.sol";
import {MaturityKeeper} from "../src/MaturityKeeper.sol";
import {CCIPRepaymentReceiver} from "../src/CCIPRepaymentReceiver.sol";
import {DistributionWaterfall} from "../src/DistributionWaterfall.sol";
import {MockERC20} from "../src/mocks/MockERC20.sol";
import {MockIdentityRegistry} from "../src/mocks/MockIdentityRegistry.sol";
import {IIdentityRegistry} from "../src/interfaces/IIdentityRegistry.sol";

/**
 * @notice Smoke test for the deployment script: runs the real `Deploy.deploy()`
 *         sequence and asserts the contracts are wired together correctly.
 *         This is what guarantees `forge script ... --broadcast` produces a
 *         working system, not just deployed addresses.
 *
 * NOT audit-ready — test scaffolding.
 */
contract DeploySmokeTest is Test {
    Deploy deployer;
    Deploy.Deployment d;

    // In a direct call the Deploy contract is the caller, so it must own the stack.
    address owner;

    function setUp() public {
        deployer = new Deploy();
        owner = address(deployer);

        // Deploy with mocks (mock USDC + mock identity) as a local/testnet demo would.
        d = deployer.deploy(owner, address(0), address(0), address(0), bytes32(0), 0);
    }

    function test_allContractsDeployed() public view {
        assertTrue(d.usdc != address(0), "usdc");
        assertTrue(d.identityRegistry != address(0), "identity");
        assertTrue(d.compliance != address(0), "compliance");
        assertTrue(d.token != address(0), "token");
        assertTrue(d.attestor != address(0), "attestor");
        assertTrue(d.por != address(0), "por");
        assertTrue(d.registry != address(0), "registry");
        assertTrue(d.vault != address(0), "vault");
        assertTrue(d.waterfall != address(0), "waterfall");
        assertTrue(d.priceOracle != address(0), "priceOracle");
    }

    function test_complianceBoundToToken() public view {
        ModularCompliance compliance = ModularCompliance(d.compliance);
        assertEq(compliance.boundToken(), d.token, "compliance not bound to token");
        assertEq(compliance.modulesLength(), 5, "expected 5 restriction modules");
    }

    function test_tokenWiredToIdentityAndCompliance() public view {
        ReceivaToken token = ReceivaToken(d.token);
        assertEq(address(token.identityRegistry()), d.identityRegistry, "identity not wired");
        assertEq(address(token.compliance()), d.compliance, "compliance not wired");
        assertEq(address(token.reserveOracle()), d.por, "reserve oracle not wired");
    }

    function test_vaultWiredToSettlementAndReserve() public view {
        FundingVault vault = FundingVault(d.vault);
        assertEq(vault.asset(), d.usdc, "vault asset != settlement token");
        assertEq(vault.settlement(), d.waterfall, "settlement role not wired");
        assertEq(address(vault.reserveOracle()), d.por, "vault reserve oracle not wired");
    }

    function test_ccipReceiverWiredToWaterfall() public view {
        CCIPRepaymentReceiver ccip = CCIPRepaymentReceiver(d.ccipReceiver);
        DistributionWaterfall waterfall = DistributionWaterfall(d.waterfall);
        assertEq(address(ccip.waterfall()), d.waterfall, "ccip waterfall not wired");
        assertEq(waterfall.distributor(), d.ccipReceiver, "waterfall distributor not wired");
    }

    function test_waterfallBoundToVault() public view {
        DistributionWaterfall waterfall = DistributionWaterfall(d.waterfall);
        assertEq(address(waterfall.vault()), d.vault, "waterfall vault not wired");
    }

    function test_registryBoundToAttestor() public view {
        ReceivableRegistry registry = ReceivableRegistry(d.registry);
        assertEq(address(registry.attestor()), d.attestor, "registry attestor not wired");
    }

    function test_keeperWiredToRegistry() public view {
        ReceivableRegistry registry = ReceivableRegistry(d.registry);
        assertEq(registry.keeper(), d.keeper, "keeper not wired");
        assertEq(address(MaturityKeeper(d.keeper).registry()), d.registry, "keeper registry not wired");
    }

    function test_porUpdaterIsConfigured() public view {
        ProofOfReserve por = ProofOfReserve(d.por);
        assertEq(por.updater(), owner, "updater should default to the deployer");
        assertEq(por.maxAge(), 2 days, "unexpected maxAge");
    }

    /// @notice The deployed system can actually run the flow end-to-end.
    function test_deployedSystemRunsLifecycle() public {
        MockIdentityRegistry identity = MockIdentityRegistry(d.identityRegistry);
        ReceivaToken token = ReceivaToken(d.token);
        ProofOfReserve por = ProofOfReserve(d.por);

        address investor = makeAddr("investor");
        address originator = makeAddr("originator");

        // Onboard investor + originator (owner is the agent/issuer in this deployment).
        identity.setVerified(investor, true);
        identity.setAccredited(investor, true);
        identity.setCountry(investor, 840);
        identity.setVerified(originator, true);
        identity.setAccredited(originator, true);
        identity.setCountry(originator, 840);

        // Attest reserves, then issue participations.
        vm.startPrank(owner);
        por.updateReserves(1_000_000e6);
        token.mint(investor, 100_000e6);
        vm.stopPrank();
        assertEq(token.balanceOf(investor), 100_000e6);

        // Investor funds the vault with the mock settlement token.
        MockERC20 usdc = MockERC20(d.usdc);
        usdc.mint(investor, 100_000e6);
        vm.startPrank(investor);
        usdc.approve(d.vault, type(uint256).max);
        FundingVault(d.vault).deposit(100_000e6, investor);
        vm.stopPrank();
        assertEq(FundingVault(d.vault).totalAssets(), 100_000e6);
    }

    // ---- Production-config guard ----
    //
    // On a live chain the Functions router is the attestation authority. If it were left
    // unset the deployer would become the router, so the deployer key could mint
    // attestations. The guard is tested directly: `vm.setEnv` values leak between tests in
    // the same file, so driving `run()` here would make these cases order-dependent.

    /// @dev Anvil's first default key — used only so `run()` has an env to read.
    uint256 constant TEST_PK = 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80;

    function test_guardRejectsMissingRouterOnLiveChain() public {
        vm.chainId(11155111); // Sepolia
        vm.expectRevert(
            bytes("DEPLOY: set CHAINLINK_FUNCTIONS_ROUTER (deployer cannot act as the DON on a live chain)")
        );
        deployer.requireProductionConfig(address(0), bytes32(uint256(0xA11CE)));
    }

    function test_guardRejectsMissingDonIdOnLiveChain() public {
        vm.chainId(11155111);
        vm.expectRevert(bytes("DEPLOY: set CHAINLINK_DON_ID for the target network"));
        deployer.requireProductionConfig(address(0x1234), bytes32(0));
    }

    function test_guardAcceptsFullConfigOnLiveChain() public {
        vm.chainId(11155111);
        deployer.requireProductionConfig(address(0x1234), bytes32(uint256(0xA11CE)));
    }

    function test_guardAllowsDeployerAsRouterOnLocalChain() public {
        vm.chainId(31337);
        deployer.requireProductionConfig(address(0), bytes32(0)); // local chains may stand in
    }

    function test_runRunsOnLocalChain() public {
        // End-to-end through run()'s env path, on a local chain where the guard permits it.
        vm.chainId(31337);
        vm.setEnv("PRIVATE_KEY", vm.toString(TEST_PK));
        vm.setEnv("USDC_ADDRESS", vm.toString(address(0)));
        vm.setEnv("IDENTITY_REGISTRY", vm.toString(address(0)));
        vm.setEnv("USE_MOCK_USDC", "true");
        vm.setEnv("USE_MOCK_IDENTITY", "true");
        vm.setEnv("CHAINLINK_FUNCTIONS_ROUTER", vm.toString(address(0)));
        vm.setEnv("CHAINLINK_DON_ID", vm.toString(bytes32(0)));
        vm.setEnv("CHAINLINK_SUBSCRIPTION_ID", "0");

        deployer.run(); // must not revert
    }
}
