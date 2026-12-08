// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {ICompliance} from "./interfaces/ICompliance.sol";
import {IModule} from "./ComplianceModules.sol";

/**
 * @title ModularCompliance
 * @notice Aggregates pluggable restriction modules and answers transfer checks on
 *         behalf of the bound permissioned token. Mirrors the T-REX (ERC-3643)
 *         ModularCompliance contract.
 *
 * Single responsibility: run the registered modules. It holds no funds and knows
 * nothing about the asset itself.
 *
 * NOT audit-ready — MVP blueprint template.
 */
contract ModularCompliance is ICompliance, Ownable2Step {
    /// @notice The token allowed to call the post-transfer hooks.
    address public boundToken;

    IModule[] public modules;
    mapping(address => bool) public isModule;

    event ModuleAdded(address indexed module);
    event ModuleRemoved(address indexed module);
    event TokenBound(address indexed previousToken, address indexed newToken);

    constructor(address initialOwner) Ownable(initialOwner) {}

    modifier onlyBoundToken() {
        require(msg.sender == boundToken, "COMPLIANCE: only token");
        _;
    }

    /// @notice Bind the token allowed to trigger the hooks (set once).
    /// @dev Set-once: `boundToken` can only move from zero to a non-zero address, so the
    ///      old/new event below fully describes the only possible transition.
    function bindToken(address token) external onlyOwner {
        require(token != address(0), "COMPLIANCE: zero token");
        require(boundToken == address(0), "COMPLIANCE: already bound");
        address previous = boundToken;
        // forge-lint: disable-next-line(missing-events-access-control)
        boundToken = token;
        emit TokenBound(previous, token);
    }

    function addModule(address module) external onlyOwner {
        require(module != address(0), "COMPLIANCE: zero module");
        require(!isModule[module], "COMPLIANCE: module exists");
        isModule[module] = true;
        modules.push(IModule(module));
        emit ModuleAdded(module);
    }

    function removeModule(address module) external onlyOwner {
        require(isModule[module], "COMPLIANCE: unknown module");
        isModule[module] = false;
        uint256 len = modules.length;
        for (uint256 i = 0; i < len; i++) {
            if (address(modules[i]) == module) {
                modules[i] = modules[len - 1];
                modules.pop();
                break;
            }
        }
        emit ModuleRemoved(module);
    }

    function modulesLength() external view returns (uint256) {
        return modules.length;
    }

    /// @notice true only when every registered module approves the transfer.
    /// @dev The loop is bounded by the owner-managed module count; one call per module
    ///      is the whole point of a pluggable compliance aggregator.
    function canTransfer(address from, address to, uint256 amount) external view returns (bool) {
        uint256 len = modules.length;
        for (uint256 i = 0; i < len; i++) {
            // forge-lint: disable-next-line(calls-loop)
            if (!modules[i].moduleCheck(from, to, amount, address(this))) {
                return false;
            }
        }
        return true;
    }

    function transferred(address from, address to, uint256 amount) external onlyBoundToken {
        uint256 len = modules.length;
        for (uint256 i = 0; i < len; i++) {
            // forge-lint: disable-next-line(calls-loop)
            modules[i].moduleTransferAction(from, to, amount);
        }
    }

    function created(address to, uint256 amount) external onlyBoundToken {
        uint256 len = modules.length;
        for (uint256 i = 0; i < len; i++) {
            // forge-lint: disable-next-line(calls-loop)
            modules[i].moduleMintAction(to, amount);
        }
    }

    function destroyed(address from, uint256 amount) external onlyBoundToken {
        uint256 len = modules.length;
        for (uint256 i = 0; i < len; i++) {
            // forge-lint: disable-next-line(calls-loop)
            modules[i].moduleBurnAction(from, amount);
        }
    }
}
