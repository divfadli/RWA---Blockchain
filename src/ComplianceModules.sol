// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IIdentityRegistry} from "./interfaces/IIdentityRegistry.sol";

/**
 * @title Restriction Modules
 * @notice Pluggable ERC-3643 ModularCompliance modules that enforce transfer
 *         restrictions in the token layer. In production these are registered
 *         on the T-REX ModularCompliance contract and run on every transfer.
 *
 * NOT audit-ready — MVP blueprint template.
 */

interface IModule {
    function moduleCheck(address from, address to, uint256 amount, address compliance) external view returns (bool);
    function moduleTransferAction(address from, address to, uint256 amount) external;
    function moduleMintAction(address to, uint256 amount) external;
    function moduleBurnAction(address from, uint256 amount) external;
}

/// @notice Blocks wallets in disallowed / sanctioned jurisdictions.
contract CountryRestrictModule is IModule {
    IIdentityRegistry public immutable registry;
    mapping(uint16 => bool) public blockedCountry;
    address public owner;

    event CountryBlockUpdated(uint16 indexed countryCode, bool blocked);

    modifier onlyOwner() {
        require(msg.sender == owner, "COUNTRY: not owner");
        _;
    }

    constructor(address registry_) {
        registry = IIdentityRegistry(registry_);
        owner = msg.sender;
    }

    function setCountryBlocked(uint16 countryCode, bool blocked) external onlyOwner {
        blockedCountry[countryCode] = blocked;
        emit CountryBlockUpdated(countryCode, blocked);
    }

    function moduleCheck(address from, address to, uint256, address) external view returns (bool) {
        if (registry.isSanctioned(from) || registry.isSanctioned(to)) return false;
        if (blockedCountry[registry.countryOf(to)]) return false;
        return true;
    }

    // These modules are decision-only: they answer `moduleCheck` and hold no state to
    // update on the post-transfer hooks, so the hooks stay empty by design.
    // forge-lint: disable-start(empty-block)
    function moduleTransferAction(address, address, uint256) external {}
    function moduleMintAction(address, uint256) external {}
    function moduleBurnAction(address, uint256) external {}
    // forge-lint: disable-end(empty-block)
}

/// @notice Restricts holding to accredited investors only.
contract AccreditationModule is IModule {
    IIdentityRegistry public immutable registry;
    bool public enabled = true;
    address public owner;

    modifier onlyOwner() {
        require(msg.sender == owner, "ACCREDIT: not owner");
        _;
    }

    constructor(address registry_) {
        registry = IIdentityRegistry(registry_);
        owner = msg.sender;
    }

    function setEnabled(bool enabled_) external onlyOwner {
        enabled = enabled_;
    }

    function moduleCheck(address, address to, uint256, address) external view returns (bool) {
        if (!enabled) return true;
        if (to == address(0)) return true; // burns allowed
        if (!registry.contains(to)) return false; // must hold valid ONCHAINID claims
        return registry.isAccredited(to);
    }

    // Decision-only module: no post-transfer state to maintain.
    // forge-lint: disable-start(empty-block)
    function moduleTransferAction(address, address, uint256) external {}
    function moduleMintAction(address, uint256) external {}
    function moduleBurnAction(address, uint256) external {}
    // forge-lint: disable-end(empty-block)
}

/// @notice Enforces a per-wallet lockup before transfers out are allowed.
contract TransferLockModule is IModule {
    mapping(address => uint64) public unlockAt;
    address public owner;

    modifier onlyOwner() {
        require(msg.sender == owner, "LOCK: not owner");
        _;
    }

    constructor() {
        owner = msg.sender;
    }

    function setLock(address wallet, uint64 timestamp) external onlyOwner {
        unlockAt[wallet] = timestamp;
    }

    function moduleCheck(address from, address, uint256, address) external view returns (bool) {
        if (from == address(0)) return true; // mints allowed
        // A lockup expiry is a policy deadline, not a pot of value: shifting it by seconds
        // changes when the holder may transfer, never how much they own.
        // forge-lint: disable-next-line(block-timestamp)
        return block.timestamp >= unlockAt[from];
    }

    // Decision-only module: no post-transfer state to maintain.
    // forge-lint: disable-start(empty-block)
    function moduleTransferAction(address, address, uint256) external {}
    function moduleMintAction(address, uint256) external {}
    function moduleBurnAction(address, uint256) external {}
    // forge-lint: disable-end(empty-block)
}

/// @notice Caps the total number of holders (regulatory-holder-count exemptions).
/// @dev Maintains a shadow ledger from the token's mint/transfer/burn hooks so it
///      can count distinct holders (an ERC-20 exposes balances, not a holder count).
contract MaxHoldersModule is IModule {
    /// @notice Maximum distinct holders allowed (0 = unlimited).
    uint256 public maxHolders;
    address public owner;

    /// @dev Module-tracked balance per wallet, used only to detect holder transitions.
    mapping(address => uint256) public shadowBalance;
    uint256 public holderCount;

    event MaxHoldersUpdated(uint256 maxHolders);
    event HolderCountUpdated(uint256 count);

    modifier onlyOwner() {
        require(msg.sender == owner, "MAXHOLD: not owner");
        _;
    }

    constructor(uint256 maxHolders_) {
        maxHolders = maxHolders_;
        owner = msg.sender;
    }

    function setMaxHolders(uint256 maxHolders_) external onlyOwner {
        maxHolders = maxHolders_;
        emit MaxHoldersUpdated(maxHolders_);
    }

    function moduleCheck(address from, address to, uint256 amount, address) external view returns (bool) {
        if (to == address(0) || maxHolders == 0) return true;
        // A mint to a wallet that is not yet a holder adds one -> enforce the cap.
        if (from == address(0) && shadowBalance[to] == 0 && amount > 0) {
            return holderCount < maxHolders;
        }
        return true;
    }

    function _add(address account, uint256 amount) internal {
        if (amount == 0) return;
        if (shadowBalance[account] == 0) {
            holderCount += 1;
            emit HolderCountUpdated(holderCount);
        }
        shadowBalance[account] += amount;
    }

    function _sub(address account, uint256 amount) internal {
        if (amount == 0) return;
        uint256 bal = shadowBalance[account];
        shadowBalance[account] = bal > amount ? bal - amount : 0;
        if (shadowBalance[account] == 0) {
            holderCount -= 1;
            emit HolderCountUpdated(holderCount);
        }
    }

    function moduleTransferAction(address from, address to, uint256 amount) external {
        _sub(from, amount);
        _add(to, amount);
    }

    function moduleMintAction(address to, uint256 amount) external {
        _add(to, amount);
    }

    function moduleBurnAction(address from, uint256 amount) external {
        _sub(from, amount);
    }
}

/// @notice Caps any single holder's balance (concentration limits).
contract MaxBalanceModule is IModule {
    /// @notice Maximum balance per holder (0 = unlimited).
    uint256 public maxBalance;
    address public owner;

    event MaxBalanceUpdated(uint256 maxBalance);

    modifier onlyOwner() {
        require(msg.sender == owner, "MAXBAL: not owner");
        _;
    }

    constructor(uint256 maxBalance_) {
        maxBalance = maxBalance_;
        owner = msg.sender;
    }

    function setMaxBalance(uint256 maxBalance_) external onlyOwner {
        maxBalance = maxBalance_;
        emit MaxBalanceUpdated(maxBalance_);
    }

    /// @dev `compliance` is the ModularCompliance aggregator; resolve the bound token
    ///      from it to read the destination's current balance.
    function moduleCheck(address, address to, uint256 amount, address compliance) external view returns (bool) {
        if (to == address(0) || maxBalance == 0) return true;
        address token = IBoundToken(compliance).boundToken();
        if (token == address(0)) return true;
        uint256 current = IERC20Balance(token).balanceOf(to);
        return current + amount <= maxBalance;
    }

    // Decision-only module: no post-transfer state to maintain.
    // forge-lint: disable-start(empty-block)
    function moduleTransferAction(address, address, uint256) external {}
    function moduleMintAction(address, uint256) external {}
    function moduleBurnAction(address, uint256) external {}
    // forge-lint: disable-end(empty-block)
}

/// @notice Minimal read interface for the aggregator's bound token.
interface IBoundToken {
    function boundToken() external view returns (address);
}

/// @notice Minimal read interface for reading a holder balance from the token.
interface IERC20Balance {
    function balanceOf(address account) external view returns (uint256);
}
