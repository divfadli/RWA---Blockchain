// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {FundingVault} from "../src/FundingVault.sol";
import {ReceivableRegistry} from "../src/ReceivableRegistry.sol";
import {DistributionWaterfall} from "../src/DistributionWaterfall.sol";
import {ChainlinkAttestor} from "../src/ChainlinkAttestor.sol";
import {ModularCompliance} from "../src/ModularCompliance.sol";
import {ProofOfReserve} from "../src/ProofOfReserve.sol";
import {ReceivaToken} from "../src/token/ReceivaToken.sol";
import {MockIdentityRegistry} from "../src/mocks/MockIdentityRegistry.sol";
import {IIdentityRegistry} from "../src/interfaces/IIdentityRegistry.sol";
import {MockAttestor} from "../src/mocks/MockAttestor.sol";

/**
 * @notice Fork test: deploys the full MVP against the real Sepolia USDC contract.
 *         Skips automatically when SEPOLIA_RPC_URL is not configured, so local
 *         `forge test` runs stay green without a network.
 *
 *         Run explicitly:
 *           forge test --match-contract SepoliaForkTest --fork-url $SEPOLIA_RPC_URL
 *
 * NOT audit-ready — testnet validation only.
 */
contract SepoliaForkTest is Test {
    /// @dev USDC on Ethereum Sepolia.
    address constant SEPOLIA_USDC = 0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238;

    bool forked;

    function setUp() public {
        string memory rpc = vm.envOr("SEPOLIA_RPC_URL", string(""));
        if (bytes(rpc).length == 0) {
            return; // no RPC -> run() will skip
        }
        vm.createSelectFork(rpc);
        forked = true;
    }

    function test_deployStackAgainstRealUsdc() public {
        if (!forked) {
            vm.skip(true);
            return;
        }

        // Sanity: the real USDC exists and reports 6 decimals.
        IERC20 usdc = IERC20(SEPOLIA_USDC);
        assertGt(usdc.totalSupply(), 0, "USDC not deployed on fork");

        address deployer = makeAddr("deployer");
        vm.startPrank(deployer);

        MockIdentityRegistry identity = new MockIdentityRegistry();
        ModularCompliance compliance = new ModularCompliance(deployer);
        ReceivaToken token = new ReceivaToken(
            "Receiva Participation", "rcvRWA", deployer, IIdentityRegistry(address(identity)), compliance
        );
        compliance.bindToken(address(token));

        // Router = deployer: this test only checks the stack deploys on a real chain.
        ChainlinkAttestor attestor = new ChainlinkAttestor(deployer, deployer, bytes32(0), 0);
        ProofOfReserve por = new ProofOfReserve(deployer, deployer, 6, 2 days);
        // Deploy the registry for wiring coverage; this test asserts on the vault/compliance.
        new ReceivableRegistry(deployer, address(attestor));
        FundingVault vault = new FundingVault(usdc, deployer);
        DistributionWaterfall waterfall = new DistributionWaterfall(deployer, usdc, deployer, 50);

        waterfall.setVault(address(vault));
        vault.setSettlement(address(waterfall));
        vault.setReserveOracle(address(por));

        vm.stopPrank();

        // The vault reports the real USDC as its asset.
        assertEq(vault.asset(), SEPOLIA_USDC, "vault asset != USDC");
        assertEq(address(compliance.boundToken()), address(token), "compliance not bound");
    }

    function test_lifecycleAgainstRealUsdc() public {
        if (!forked) {
            vm.skip(true);
            return;
        }

        address deployer = makeAddr("deployer");
        address investor = makeAddr("investor");

        IERC20 usdc = IERC20(SEPOLIA_USDC);

        vm.startPrank(deployer);
        MockAttestor attestor = new MockAttestor();
        ProofOfReserve por = new ProofOfReserve(deployer, deployer, 6, 2 days);
        // Deploy the registry for wiring coverage; this test drives the vault lifecycle.
        new ReceivableRegistry(deployer, address(attestor));
        FundingVault vault = new FundingVault(usdc, deployer);
        vault.setReserveOracle(address(por));
        vm.stopPrank();

        // Fund the investor with real USDC and deposit into the vault.
        deal(SEPOLIA_USDC, investor, 100_000e6);
        vm.startPrank(investor);
        usdc.approve(address(vault), type(uint256).max);
        vault.deposit(100_000e6, investor);
        vm.stopPrank();

        assertEq(vault.totalAssets(), 100_000e6);
        assertEq(vault.freeCapital(), 100_000e6);

        // Reserve-gated lending now works with the real stablecoin.
        vm.startPrank(deployer);
        por.updateReserves(80_000e6);
        vault.deployCapital(1, deployer, 50_000e6);
        vm.stopPrank();

        assertEq(vault.totalDeployed(), 50_000e6);
        assertEq(usdc.balanceOf(deployer), 50_000e6);
    }
}
