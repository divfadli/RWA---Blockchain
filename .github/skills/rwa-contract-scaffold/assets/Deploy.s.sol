// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/**
 * @title Deploy
 * @notice Foundry deploy script for an RWA MVP. Deploy order matters:
 *         identity -> compliance -> token -> registry -> vault -> attestor -> waterfall.
 *
 * Key patterns (learned from real deploys):
 *   - NEVER use `msg.sender` inside a broadcast — derive the deployer with `vm.addr(pk)`.
 *   - Extract the sequence into a plain `deploy(...)` so a smoke test can call it and
 *     assert the wiring; keep `run()` thin.
 *   - Support mock settlement/identity so the whole stack can deploy on a local node.
 *   - Default any required oracle forwarder to the deployer (don't pass address(0)).
 *
 * NOT audit-ready — testnet deployment template only.
 *
 * Usage:
 *   PRIVATE_KEY=0x... USE_MOCK_USDC=true USE_MOCK_IDENTITY=true \
 *   forge script script/Deploy.s.sol --rpc-url $SEPOLIA_RPC_URL --broadcast
 */
import {Script, console2} from "forge-std/Script.sol";
import {ReceivableRegistry} from "../src/ReceivableRegistry.sol";
import {MaturityKeeper} from "../src/MaturityKeeper.sol";
import {FundingVault} from "../src/FundingVault.sol";
import {ChainlinkAttestor} from "../src/ChainlinkAttestor.sol";
import {MockERC20} from "../src/mocks/MockERC20.sol";
import {MockIdentityRegistry} from "../src/mocks/MockIdentityRegistry.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

contract Deploy is Script {
    struct Deployment {
        address usdc;
        address identityRegistry;
        address attestor;
        address registry;
        address keeper;
        address vault;
    }

    /// @notice Read config from env and broadcast the deployment.
    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address usdc = vm.envOr("USDC_ADDRESS", address(0));
        address identityRegistry = vm.envOr("IDENTITY_REGISTRY", address(0));
        address router = vm.envOr("CHAINLINK_ROUTER", address(0));
        bytes32 donId = vm.envOr("CHAINLINK_DON_ID", bytes32(0));
        uint64 subId = uint64(vm.envOr("CHAINLINK_SUBSCRIPTION_ID", uint256(0)));

        // msg.sender is invalid inside a broadcast; derive the deployer from the key.
        address deployer = vm.addr(pk);

        vm.startBroadcast(pk);
        Deployment memory d = deploy(deployer, usdc, identityRegistry, router, donId, subId);
        vm.stopBroadcast();

        console2.log("USDC (if mock):", d.usdc);
        console2.log("IdentityRegistry:", d.identityRegistry);
        console2.log("ChainlinkAttestor:", d.attestor);
        console2.log("ReceivableRegistry:", d.registry);
        console2.log("MaturityKeeper:", d.keeper);
        console2.log("FundingVault:", d.vault);
    }

    /// @notice Deployment sequence, callable from a test (no broadcast).
    /// @dev Constructor signatures MUST match the contracts copied from the blueprint
    ///      skill's assets/contracts/ — keep this in step when you adapt them.
    function deploy(
        address deployer,
        address usdc,
        address identityRegistry,
        address router,
        bytes32 donId,
        uint64 subId
    ) public returns (Deployment memory d) {
        // Settlement token: real USDC, or a mock for local/testnet demos.
        if (usdc == address(0)) {
            usdc = address(new MockERC20("Mock USD Coin", "mUSDC"));
        }
        // Identity registry: T-REX / ONCHAINID, or a mock for demos.
        if (identityRegistry == address(0)) {
            identityRegistry = address(new MockIdentityRegistry());
        }

        // 1. Identity + compliance layer (ERC-3643 / ONCHAINID) — deploy T-REX here.
        // 2. Permissioned security token (ERC-3643) wired to identity + compliance.

        // 3. Oracle attestor (Chainlink Functions in production).
        //    Matches the blueprint template: (router, donId, subscriptionId).
        ChainlinkAttestor attestor = new ChainlinkAttestor(router, donId, subId);

        // 4. Asset registry, gated by the attestor.
        ReceivableRegistry registry = new ReceivableRegistry(deployer, address(attestor));

        // 4b. Maturity keeper (Chainlink Automation) — wire the registry's keeper role.
        MaturityKeeper keeper = new MaturityKeeper(deployer, registry);
        registry.setKeeper(address(keeper));

        // 5. Funding vault (ERC-4626) on the settlement stablecoin.
        FundingVault vault = new FundingVault(IERC20(usdc), deployer);

        // 6. Distribution waterfall + wire permissions (AGENT / ISSUER / settlement roles).

        d = Deployment({
            usdc: usdc,
            identityRegistry: identityRegistry,
            attestor: address(attestor),
            registry: address(registry),
            keeper: address(keeper),
            vault: address(vault)
        });
    }
}
