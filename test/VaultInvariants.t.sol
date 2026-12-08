// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {FundingVault} from "../src/FundingVault.sol";
import {ProofOfReserve} from "../src/ProofOfReserve.sol";
import {MockERC20} from "../src/mocks/MockERC20.sol";

/**
 * @title VaultHandler
 * @notice Drives random, bounded state transitions against the vault so the
 *         invariant suite can assert properties that must hold after ANY sequence.
 */
contract VaultHandler is Test {
    FundingVault public vault;
    MockERC20 public usdc;
    ProofOfReserve public por;

    address public originator = makeAddr("originator");
    address[] public actors;

    /// @notice Total USDC minted into the closed system (deposits + simulated repayments).
    uint256 public ghostMinted;

    constructor(FundingVault vault_, MockERC20 usdc_, ProofOfReserve por_) {
        vault = vault_;
        usdc = usdc_;
        por = por_;
        actors.push(makeAddr("actor0"));
        actors.push(makeAddr("actor1"));
        actors.push(makeAddr("actor2"));
    }

    function actorCount() external view returns (uint256) {
        return actors.length;
    }

    function _actor(uint256 seed) internal view returns (address) {
        return actors[seed % actors.length];
    }

    function deposit(uint256 actorSeed, uint256 amountSeed) public {
        address a = _actor(actorSeed);
        uint256 amount = bound(amountSeed, 1e6, 500_000e6);
        usdc.mint(a, amount);
        ghostMinted += amount;
        vm.startPrank(a);
        usdc.approve(address(vault), amount);
        vault.deposit(amount, a);
        vm.stopPrank();
    }

    function requestWithdraw(uint256 actorSeed, uint256 shareSeed) public {
        address a = _actor(actorSeed);
        uint256 bal = vault.balanceOf(a);
        if (bal == 0) return;
        uint256 shares = bound(shareSeed, 1, bal);
        vm.prank(a);
        vault.requestWithdraw(shares);
    }

    function process() public {
        if (vault.queueLength() > 0) {
            vault.processWithdrawQueue();
        }
    }

    function cancel(uint256 indexSeed) public {
        uint256 head = vault.queueHead();
        uint256 len = vault.withdrawQueueTail();
        if (head >= len) return;
        uint256 index = bound(indexSeed, head, len - 1);
        (address owner,,, bool cancelled) = vault.requestAt(index);
        if (cancelled) return;
        vm.prank(owner);
        vault.cancelWithdrawRequest(index);
    }

    function deploy(uint256 amountSeed) public {
        uint256 free = vault.freeCapital();
        if (free == 0) return;
        uint256 amount = bound(amountSeed, 1, free);

        // Respect the reserve gate, mirroring what the vault enforces.
        uint256 reserves = por.reserves();
        uint256 maxByReserves = reserves > vault.totalDeployed() ? reserves - vault.totalDeployed() : 0;
        if (amount > maxByReserves) amount = maxByReserves;
        if (amount == 0) return;

        vault.deployCapital(1, originator, amount);
    }

    function repay(uint256 amountSeed) public {
        uint256 deployed = vault.deployedCapital(1);
        if (deployed == 0) return;
        uint256 principal = bound(amountSeed, 1, deployed);
        uint256 yieldAmount = principal / 20; // 5% interest

        // Simulate the waterfall having transferred principal + interest in.
        usdc.mint(address(vault), principal + yieldAmount);
        ghostMinted += principal + yieldAmount;

        vault.onRepayment(1, principal, yieldAmount);
    }

    function defaultAsset() public {
        if (vault.deployedCapital(1) > 0) {
            vault.recordDefault(1);
        }
    }

    function fundFirstLoss(uint256 seed) public {
        address a = _actor(seed);
        uint256 amount = bound(seed, 1e6, 50_000e6);
        usdc.mint(a, amount);
        ghostMinted += amount;
        vm.startPrank(a);
        usdc.approve(address(vault), amount);
        vault.fundFirstLoss(amount);
        vm.stopPrank();
    }

    function updateReserves(uint256 seed) public {
        // Keep reserves >= currently deployed so the deploy gate stays satisfiable,
        // while still letting the fuzzer move the number around.
        uint256 floor = vault.totalDeployed();
        uint256 r = bound(seed, floor, floor + 100_000_000e6);
        por.updateReserves(int256(r));
    }
}

/**
 * @notice Stateful invariant tests for FundingVault. Run with:
 *           forge test --match-contract VaultInvariantTest
 *
 * NOT audit-ready — pre-audit hardening only.
 */
contract VaultInvariantTest is Test {
    MockERC20 usdc;
    FundingVault vault;
    ProofOfReserve por;
    VaultHandler handler;

    function setUp() public {
        usdc = new MockERC20("USD Coin", "USDC");
        vault = new FundingVault(usdc, address(this));
        por = new ProofOfReserve(address(this), address(this), 6, 3650 days); // effectively never stale

        handler = new VaultHandler(vault, usdc, por);

        // Hand control to the handler and arm the reserve oracle.
        vault.setReserveOracle(address(por));
        vault.transferOwnership(address(handler));
        por.updateReserves(int256(uint256(100_000_000e6)));
        por.setUpdater(address(handler));

        targetContract(address(handler));
    }

    /// @dev Sum of remaining shares across all pending queue entries.
    function _queueRemainingSum() internal view returns (uint256 sum) {
        uint256 head = vault.queueHead();
        uint256 len = vault.withdrawQueueTail();
        for (uint256 i = head; i < len; i++) {
            (,, uint256 remaining,) = vault.requestAt(i);
            sum += remaining;
        }
    }

    /// @dev Sum of USDC held by every address in the closed system.
    function _systemUsdc() internal view returns (uint256 sum) {
        sum += usdc.balanceOf(address(vault));
        sum += usdc.balanceOf(handler.originator());
        uint256 n = handler.actorCount();
        for (uint256 i = 0; i < n; i++) {
            sum += usdc.balanceOf(handler.actors(i));
        }
    }

    /// @notice Escrowed shares held by the vault equal the queued share total.
    function invariant_vaultEscrowEqualsQueuedShares() public view {
        assertEq(vault.balanceOf(address(vault)), vault.totalQueuedShares());
    }

    /// @notice The queue's own remaining-sum matches the tracked total.
    function invariant_queueRemainingMatchesTotal() public view {
        assertEq(_queueRemainingSum(), vault.totalQueuedShares());
    }

    /// @notice Queued shares never exceed total shares outstanding.
    function invariant_queuedLeTotalSupply() public view {
        assertLe(vault.totalQueuedShares(), vault.totalSupply());
    }

    /// @notice Deployed capital never exceeds freshly attested reserves.
    function invariant_deployedWithinReserves() public view {
        assertLe(vault.totalDeployed(), por.reserves());
    }

    /// @notice USDC is conserved across the closed system
    ///         (deposits + simulated repayments in == balances across all parties).
    function invariant_usdcConservation() public view {
        assertEq(_systemUsdc(), handler.ghostMinted());
    }

    /// @notice Idle capital is never negative relative to NAV.
    function invariant_freeCapitalLeTotalAssets() public view {
        assertLe(vault.freeCapital(), vault.totalAssets());
    }

    /// @notice The first-loss reserve never exceeds the vault's actual token balance
    ///         (it is an earmark, not a claim on deployed capital).
    function invariant_reserveWithinBalance() public view {
        assertLe(vault.firstLossReserve(), usdc.balanceOf(address(vault)));
    }

    /// @notice `maxWithdraw` never overstates: for every actor it is bounded by the idle
    ///         (immediately-withdrawable) capital and by the actor's claim on NAV.
    function invariant_maxWithdrawWithinIdle() public view {
        uint256 idle = vault.freeCapital();
        for (uint256 i = 0; i < handler.actorCount(); i++) {
            address a = handler.actors(i);
            uint256 m = vault.maxWithdraw(a);
            assertLe(m, idle);
            assertLe(m, vault.convertToAssets(vault.balanceOf(a)));
        }
    }
}
