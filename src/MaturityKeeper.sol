// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {ReceivableRegistry} from "./ReceivableRegistry.sol";

/**
 * @title MaturityKeeper
 * @notice Chainlink Automation–compatible keeper that flags receivables past maturity
 *         so settlement/default handling can begin without a manual scan.
 *
 * Oracle:  Chainlink Automation (Keepers).
 * Trigger: `checkUpkeep` returns true while any receivables are past maturity and still
 *          unresolved; the DON then calls `performUpkeep`, which advances a cursor and
 *          calls `ReceivableRegistry.markMatured` for each due asset.
 *
 * Single responsibility: drive the maturity transition. It does NOT settle, distribute,
 * or hold funds.
 *
 * NOT audit-ready — MVP blueprint template.
 */
contract MaturityKeeper is Ownable {
    ReceivableRegistry public immutable registry;

    /// @notice Cursor of the next tokenId to inspect (ids start at 1).
    uint256 public cursor = 1;
    /// @notice Max assets to advance in a single performUpkeep (bounds gas).
    uint256 public batchSize = 20;

    event Matured(uint256 indexed tokenId);
    event CursorAdvanced(uint256 cursor);
    event BatchSizeUpdated(uint256 batchSize);

    constructor(address initialOwner, ReceivableRegistry registry_) Ownable(initialOwner) {
        require(address(registry_) != address(0), "KEEPER: zero registry");
        registry = registry_;
    }

    /// @notice Scan from the cursor and report whether any asset is due for maturity.
    /// @return upkeepNeeded true when at least one asset is past maturity and unresolved
    /// @return performData abi-encoded (startId, count) window to process
    function checkUpkeep(bytes calldata) external view returns (bool upkeepNeeded, bytes memory performData) {
        uint256 count = registry.assetCount();
        uint256 start = cursor > count ? 1 : cursor; // wrap around when past the end
        uint256 due;
        uint256 scanned;
        uint256 id = start;

        // Single bounded pass from the cursor over the asset range.
        for (uint256 i = 0; i < count && scanned < batchSize; i++) {
            if (id > count) id = 1;
            if (registry.needsSettlement(id)) due++;
            id++;
            scanned++;
        }

        upkeepNeeded = due > 0;
        performData = abi.encode(start, batchSize);
    }

    /// @notice Called by the automation network. Marks due assets matured and advances
    ///         the cursor. Callable directly too (for tests / manual pokes).
    /// @param performData abi-encoded (startId, count) window returned by checkUpkeep
    function performUpkeep(bytes calldata performData) external {
        (uint256 start, uint256 count) = abi.decode(performData, (uint256, uint256));
        uint256 total = registry.assetCount();
        require(total > 0, "KEEPER: no assets");

        uint256 id = start;
        for (uint256 i = 0; i < count; i++) {
            if (id > total) id = 1;
            if (registry.needsSettlement(id)) {
                registry.markMatured(id);
                emit Matured(id);
            }
            id++;
        }

        cursor = id > total ? 1 : id;
        emit CursorAdvanced(cursor);
    }

    function setBatchSize(uint256 batchSize_) external onlyOwner {
        require(batchSize_ > 0 && batchSize_ <= 200, "KEEPER: bad batch");
        batchSize = batchSize_;
        emit BatchSizeUpdated(batchSize_);
    }
}
