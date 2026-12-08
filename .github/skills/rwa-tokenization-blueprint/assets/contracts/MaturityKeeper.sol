// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {ReceivableRegistry} from "./ReceivableRegistry.sol";

/**
 * @title MaturityKeeper
 * @notice Chainlink Automation–compatible keeper that flags receivables past maturity.
 *
 * Oracle:  Chainlink Automation (Keepers).
 * Trigger: `checkUpkeep` returns true while any receivable is past maturity and still
 *          needs the transition; the DON then calls `performUpkeep`.
 *
 * Single responsibility: drive the maturity transition. Settlement and distribution
 * live elsewhere.
 *
 * MVP/blueprint template — NOT audit-ready.
 */
contract MaturityKeeper is Ownable {
    ReceivableRegistry public immutable registry;

    /// @notice Cursor of the next tokenId to inspect (ids start at 1).
    uint256 public cursor = 1;
    /// @notice Max assets to advance in one performUpkeep (bounds gas).
    uint256 public batchSize = 20;

    event Matured(uint256 indexed tokenId);
    event CursorAdvanced(uint256 cursor);

    constructor(address initialOwner, ReceivableRegistry registry_) Ownable(initialOwner) {
        require(address(registry_) != address(0), "KEEPER: zero registry");
        registry = registry_;
    }

    /// @notice Report whether any asset is due for maturity.
    /// @return upkeepNeeded true when at least one asset needs the transition
    /// @return performData abi-encoded (startId, count) window to process
    function checkUpkeep(bytes calldata) external view returns (bool upkeepNeeded, bytes memory performData) {
        uint256 count = registry.assetCount();
        uint256 start = cursor > count ? 1 : cursor;
        uint256 due;
        uint256 id = start;

        for (uint256 i = 0; i < count && i < batchSize; i++) {
            if (id > count) id = 1;
            if (registry.needsSettlement(id)) due++;
            id++;
        }

        upkeepNeeded = due > 0;
        performData = abi.encode(start, batchSize);
    }

    /// @notice Called by the Automation network (or anyone, safely).
    /// @dev Idempotent: `needsSettlement` excludes already-matured assets, so a
    ///      repeated run is a no-op rather than a revert.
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
    }
}
