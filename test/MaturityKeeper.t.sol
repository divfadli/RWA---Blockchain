// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {ReceivableRegistry} from "../src/ReceivableRegistry.sol";
import {MaturityKeeper} from "../src/MaturityKeeper.sol";
import {MockAttestor} from "../src/mocks/MockAttestor.sol";

contract MaturityKeeperTest is Test {
    MockAttestor attestor;
    ReceivableRegistry registry;
    MaturityKeeper keeper;

    address owner = address(this);
    address originator = makeAddr("originator");

    function setUp() public {
        attestor = new MockAttestor();
        registry = new ReceivableRegistry(owner, address(attestor));
        keeper = new MaturityKeeper(owner, registry);
        registry.setKeeper(address(keeper));
    }

    function _mintAsset(bytes32 id, uint64 maturity) internal returns (uint256 tokenId) {
        attestor.set(id, true, 100_000e6, maturity);
        tokenId = registry.mintReceivable(originator, id, "ipfs://doc", 100_000e6, maturity);
    }

    function test_noUpkeepBeforeMaturity() public {
        _mintAsset(keccak256("a"), uint64(block.timestamp + 30 days));
        (bool needed,) = keeper.checkUpkeep("");
        assertFalse(needed);
    }

    function test_upkeepAfterMaturity() public {
        _mintAsset(keccak256("a"), uint64(block.timestamp + 30 days));
        vm.warp(block.timestamp + 31 days);

        (bool needed, bytes memory data) = keeper.checkUpkeep("");
        assertTrue(needed);

        keeper.performUpkeep(data);
        (,,,,, bool matured,,) = registry.assets(1);
        assertTrue(matured);
    }

    function test_marksOnlyDueAssets() public {
        uint256 due = _mintAsset(keccak256("due"), uint64(block.timestamp + 10 days));
        uint256 notDue = _mintAsset(keccak256("notDue"), uint64(block.timestamp + 90 days));

        vm.warp(block.timestamp + 11 days);
        (, bytes memory data) = keeper.checkUpkeep("");
        keeper.performUpkeep(data);

        (,,,,, bool m1,,) = registry.assets(due);
        (,,,,, bool m2,,) = registry.assets(notDue);
        assertTrue(m1, "due asset should be matured");
        assertFalse(m2, "future asset should not be matured");
    }

    function test_settledAssetsAreSkipped() public {
        uint256 tokenId = _mintAsset(keccak256("a"), uint64(block.timestamp + 10 days));
        vm.warp(block.timestamp + 11 days);

        // Settle it manually before the keeper runs.
        registry.markSettled(tokenId);
        (bool needed,) = keeper.checkUpkeep("");
        assertFalse(needed, "settled asset should not need upkeep");
    }

    function test_defaultedAssetsAreSkipped() public {
        uint256 tokenId = _mintAsset(keccak256("a"), uint64(block.timestamp + 10 days));
        vm.warp(block.timestamp + 11 days);
        registry.markDefaulted(tokenId);

        (bool needed,) = keeper.checkUpkeep("");
        assertFalse(needed);
    }

    function test_performUpkeepIdempotent() public {
        _mintAsset(keccak256("a"), uint64(block.timestamp + 10 days));
        vm.warp(block.timestamp + 11 days);

        (, bytes memory data) = keeper.checkUpkeep("");
        keeper.performUpkeep(data);
        // A second run finds nothing due - no revert.
        keeper.performUpkeep(data);

        (bool needed,) = keeper.checkUpkeep("");
        assertFalse(needed);
    }

    function test_registryBlocksNonKeeperMaturity() public {
        _mintAsset(keccak256("a"), uint64(block.timestamp + 10 days));
        vm.warp(block.timestamp + 11 days);

        vm.prank(makeAddr("stranger"));
        vm.expectRevert("REGISTRY: not authorized");
        registry.markMatured(1);
    }

    function test_registryBlocksPrematureMaturity() public {
        _mintAsset(keccak256("a"), uint64(block.timestamp + 30 days));
        vm.expectRevert("REGISTRY: not yet matured");
        registry.markMatured(1);
    }
}
