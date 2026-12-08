// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {ReceivableRegistry} from "../src/ReceivableRegistry.sol";
import {FundingVault} from "../src/FundingVault.sol";
import {ChainlinkAttestor} from "../src/ChainlinkAttestor.sol";
import {DistributionWaterfall} from "../src/DistributionWaterfall.sol";
import {MockERC20} from "../src/mocks/MockERC20.sol";
import {MockAttestor} from "../src/mocks/MockAttestor.sol";

contract LifecycleTest is Test {
    MockERC20 usdc;
    MockAttestor attestor;
    ReceivableRegistry registry;
    FundingVault vault;
    DistributionWaterfall waterfall;

    address owner = address(this);
    address investor = makeAddr("investor");
    address originator = makeAddr("originator");

    bytes32 constant ASSET_ID = keccak256("invoice-001");
    uint256 constant FACE_VALUE = 100_000e6; // 100k USDC
    uint64 maturity;

    function setUp() public {
        maturity = uint64(block.timestamp + 30 days);
        usdc = new MockERC20("USD Coin", "USDC");
        attestor = new MockAttestor();
        registry = new ReceivableRegistry(owner, address(attestor));
        vault = new FundingVault(usdc, owner);
        waterfall = new DistributionWaterfall(owner, usdc, owner, 50); // 0.5%
        waterfall.setVault(address(vault));
        vault.setSettlement(address(waterfall)); // allow the waterfall to post repayments

        // Fund investor and approve the vault.
        usdc.mint(investor, 1_000_000e6);
        vm.prank(investor);
        usdc.approve(address(vault), type(uint256).max);
    }

    function test_fullLifecycle() public {
        // 1. Oracle attests the invoice.
        attestor.set(ASSET_ID, true, FACE_VALUE, maturity);

        // 2. Registry mints the asset NFT.
        uint256 tokenId = registry.mintReceivable(originator, ASSET_ID, "ipfs://doc", FACE_VALUE, maturity);
        assertEq(registry.ownerOf(tokenId), originator);

        // 3. Investor funds the vault.
        vm.prank(investor);
        vault.deposit(100_000e6, investor);
        assertEq(vault.totalAssets(), 100_000e6);
        assertEq(vault.freeCapital(), 100_000e6);

        // 4. Vault deploys capital to the originator.
        uint256 principal = 95_000e6;
        vault.deployCapital(tokenId, originator, principal); // 5% discount
        assertEq(usdc.balanceOf(originator), principal);
        assertEq(vault.totalDeployed(), principal);
        assertEq(vault.freeCapital(), 5_000e6);
        assertEq(vault.totalAssets(), 100_000e6); // deployed capital still counts toward NAV

        // 5. Debtor repays the full face value into the waterfall.
        //    waterfall: fee (0.5% of gross) + principal + yield + residual must equal FACE_VALUE.
        //    100k = 500 (fee) + 95k (principal) + 4.5k (yield) + 0 (residual).
        usdc.mint(address(waterfall), FACE_VALUE);
        uint256 yieldAmount = 4_500e6;
        waterfall.distribute(tokenId, principal, yieldAmount, FACE_VALUE);

        // 6. Vault receives principal + yield; the 0.5% fee came out of the debtor's gross.
        uint256 fee = (FACE_VALUE * 50) / 10_000; // 500e6
        assertEq(vault.totalDeployed(), 0);
        assertEq(vault.totalAssets(), 100_000e6 + yieldAmount); // deposit + earned yield = 104.5k
        assertEq(usdc.balanceOf(address(this)), fee); // fee recipient == owner (this)

        registry.markSettled(tokenId);
        (,,,,,, bool settled,) = registry.assets(tokenId);
        assertTrue(settled);
    }

    function test_mintRevertsWithoutAttestation() public {
        // No oracle attestation set -> mint must revert.
        vm.expectRevert("REGISTRY: unverified asset");
        registry.mintReceivable(originator, ASSET_ID, "ipfs://doc", FACE_VALUE, maturity);
    }

    function test_mintRevertsOnValueMismatch() public {
        attestor.set(ASSET_ID, true, FACE_VALUE, maturity);
        vm.expectRevert("REGISTRY: value mismatch");
        registry.mintReceivable(originator, ASSET_ID, "ipfs://doc", FACE_VALUE + 1, maturity);
    }

    function test_deployRevertsWithoutFreeCapital() public {
        attestor.set(ASSET_ID, true, FACE_VALUE, maturity);
        uint256 tokenId = registry.mintReceivable(originator, ASSET_ID, "ipfs://doc", FACE_VALUE, maturity);

        vm.expectRevert("VAULT: insufficient free capital");
        vault.deployCapital(tokenId, originator, 1e6); // no deposits yet
    }

    function test_defaultWritesOffPrincipal() public {
        attestor.set(ASSET_ID, true, FACE_VALUE, maturity);
        uint256 tokenId = registry.mintReceivable(originator, ASSET_ID, "ipfs://doc", FACE_VALUE, maturity);

        vm.prank(investor);
        vault.deposit(100_000e6, investor);
        vault.deployCapital(tokenId, originator, 95_000e6);
        assertEq(vault.totalAssets(), 100_000e6); // NAV intact while capital is deployed

        // Debtor defaults: write off the deployed principal.
        vault.recordDefault(tokenId);
        assertEq(vault.totalDeployed(), 0);
        assertEq(vault.totalAssets(), 5_000e6); // NAV drops to the undeployed remainder

        registry.markDefaulted(tokenId);
        (,,,,,,, bool defaulted) = registry.assets(tokenId);
        assertTrue(defaulted);
    }

    function test_withdrawQueueProcessesAfterRepayment() public {
        attestor.set(ASSET_ID, true, FACE_VALUE, maturity);
        uint256 tokenId = registry.mintReceivable(originator, ASSET_ID, "ipfs://doc", FACE_VALUE, maturity);
        // Investor deposits 100k; vault deploys 95k to the originator.
        vm.prank(investor);
        vault.deposit(100_000e6, investor);
        vault.deployCapital(tokenId, originator, 95_000e6);

        // Investor wants to exit but only 5k is idle -> an immediate redeem would revert.
        uint256 shares = vault.balanceOf(investor);
        vm.prank(investor);
        vm.expectRevert();
        vault.redeem(shares, investor, investor);

        // Queue the redemption instead - shares are escrowed.
        vm.prank(investor);
        vault.requestWithdraw(shares);
        assertEq(vault.balanceOf(investor), 0);
        assertEq(vault.balanceOf(address(vault)), shares);
        assertEq(vault.queueLength(), 1);

        uint256 balanceBefore = usdc.balanceOf(investor);

        // Debtor repays: principal frees up and the queue auto-processes.
        usdc.mint(address(waterfall), FACE_VALUE);
        waterfall.distribute(tokenId, 95_000e6, 4_500e6, FACE_VALUE);

        assertEq(vault.queueLength(), 0);
        assertEq(vault.balanceOf(address(vault)), 0);
        // Investor redeems at post-repayment NAV: 100k deposit + 4.5k yield (fee came from debtor's gross).
        assertApproxEqAbs(usdc.balanceOf(investor) - balanceBefore, 104_500e6, 2);
    }

    function test_withdrawQueueIsProRataNotStarving() public {
        attestor.set(ASSET_ID, true, FACE_VALUE, maturity);
        uint256 tokenId = registry.mintReceivable(originator, ASSET_ID, "ipfs://doc", FACE_VALUE, maturity);

        // Two investors: big (90k) and small (10k). Only 5k stays idle after deployment.
        address big = makeAddr("big");
        address small = makeAddr("small");
        usdc.mint(big, 90_000e6);
        usdc.mint(small, 10_000e6);

        vm.prank(big);
        usdc.approve(address(vault), type(uint256).max);
        vm.prank(small);
        usdc.approve(address(vault), type(uint256).max);
        vm.prank(big);
        vault.deposit(90_000e6, big);
        vm.prank(small);
        vault.deposit(10_000e6, small);

        vault.deployCapital(tokenId, originator, 95_000e6); // leaves 5k idle

        // Both queue their full exit. The big request is the head (queued first).
        uint256 bigShares = vault.balanceOf(big);
        uint256 smallShares = vault.balanceOf(small);
        vm.prank(big);
        vault.requestWithdraw(bigShares);
        vm.prank(small);
        vault.requestWithdraw(smallShares);

        // Only 5k idle is released now. Under FIFO the big head would absorb it all and
        // the small request would starve. Pro-rata must pay the small request too.
        vault.processWithdrawQueue();

        assertGt(usdc.balanceOf(small), 0, "small request starved");
        // 5k split 90/10 -> small gets ~500, big gets ~4500.
        assertApproxEqAbs(usdc.balanceOf(small), (5_000e6 * smallShares) / (bigShares + smallShares), 1e6);
        assertGt(usdc.balanceOf(big), 0, "big got nothing");

        // Neither is fully filled yet; both remain pending.
        assertEq(vault.queueLength(), 2);
        assertGt(vault.headRemaining(), 0);
    }
}
