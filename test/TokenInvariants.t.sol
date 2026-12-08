// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {ReceivaToken} from "../src/token/ReceivaToken.sol";
import {ModularCompliance} from "../src/ModularCompliance.sol";
import {MockIdentityRegistry} from "../src/mocks/MockIdentityRegistry.sol";
import {AccreditationModule} from "../src/ComplianceModules.sol";

/**
 * @title TokenHandler
 * @notice Drives bounded random actions against ReceivaToken so the invariant suite
 *         can assert properties that must hold after ANY call sequence.
 */
contract TokenHandler is Test {
    ReceivaToken public token;
    MockIdentityRegistry public registry;

    address[] public actors;

    constructor(ReceivaToken token_, MockIdentityRegistry registry_) {
        token = token_;
        registry = registry_;
        actors.push(makeAddr("a0"));
        actors.push(makeAddr("a1"));
        actors.push(makeAddr("a2"));
        actors.push(makeAddr("a3"));
    }

    function actorCount() external view returns (uint256) {
        return actors.length;
    }

    function _actor(uint256 seed) internal view returns (address) {
        return actors[seed % actors.length];
    }

    function mint(uint256 actorSeed, uint256 amountSeed) public {
        address a = _actor(actorSeed);
        uint256 amount = bound(amountSeed, 1e18, 1_000e18);
        token.mint(a, amount);
    }

    function burn(uint256 actorSeed, uint256 amountSeed) public {
        address a = _actor(actorSeed);
        uint256 bal = token.balanceOf(a);
        if (bal == 0) return;
        token.burn(a, bound(amountSeed, 1, bal));
    }

    function freezePartial(uint256 actorSeed, uint256 amountSeed) public {
        address a = _actor(actorSeed);
        uint256 bal = token.balanceOf(a);
        if (bal == 0) return;
        token.freezePartialTokens(a, bound(amountSeed, 1, bal));
    }

    function unfreezePartial(uint256 actorSeed, uint256 amountSeed) public {
        address a = _actor(actorSeed);
        uint256 f = token.frozenTokens(a);
        if (f == 0) return;
        token.unfreezePartialTokens(a, bound(amountSeed, 1, f));
    }

    function freeze(uint256 actorSeed, bool flag) public {
        token.freeze(_actor(actorSeed), flag);
    }

    function transfer(uint256 fromSeed, uint256 toSeed, uint256 amountSeed) public {
        address from = _actor(fromSeed);
        address to = _actor(toSeed);
        if (from == to) return;
        uint256 maxMove = token.transferableBalanceOf(from);
        if (maxMove == 0) return;
        vm.prank(from);
        token.transfer(to, bound(amountSeed, 1, maxMove));
    }

    function forcedTransfer(uint256 fromSeed, uint256 toSeed, uint256 amountSeed) public {
        address from = _actor(fromSeed);
        address to = _actor(toSeed);
        if (from == to) return;
        uint256 bal = token.balanceOf(from);
        if (bal == 0) return;
        try token.forcedTransfer(from, to, bound(amountSeed, 1, bal)) {} catch {}
    }

    function recovery(uint256 lostSeed, uint256 newSeed) public {
        address lost = _actor(lostSeed);
        address replacement = makeAddr(string(abi.encodePacked("recovered-", newSeed)));
        registry.setVerified(replacement, true);
        registry.setAccredited(replacement, true);
        registry.setCountry(replacement, 840);
        token.recoveryAddress(lost, replacement, address(0));
    }
}

/**
 * @notice Stateful invariant tests for ReceivaToken's compliance surface.
 *         Run with: forge test --match-contract TokenInvariantTest
 *
 * NOT audit-ready — pre-audit hardening only.
 */
contract TokenInvariantTest is Test {
    ReceivaToken token;
    MockIdentityRegistry registry;
    ModularCompliance compliance;
    TokenHandler handler;

    address probe = makeAddr("probe");

    function setUp() public {
        registry = new MockIdentityRegistry();
        compliance = new ModularCompliance(address(this));
        token = new ReceivaToken("Receiva Participation", "rcvRWA", address(this), registry, compliance);
        compliance.bindToken(address(token));
        compliance.addModule(address(new AccreditationModule(address(registry))));

        handler = new TokenHandler(token, registry);

        // Onboard all actors so transfers are otherwise permitted.
        for (uint256 i = 0; i < handler.actorCount(); i++) {
            address a = handler.actors(i);
            registry.setVerified(a, true);
            registry.setAccredited(a, true);
            registry.setCountry(a, 840);
        }

        // The probe recipient is verified so canTransfer isolates the freeze logic.
        registry.setVerified(probe, true);
        registry.setAccredited(probe, true);
        registry.setCountry(probe, 840);

        // Grant the handler agent rights and hand it ownership.
        token.addAgent(address(handler));
        token.transferOwnership(address(handler));

        targetContract(address(handler));
    }

    /// @notice A wallet's partially frozen amount can never exceed its balance.
    function invariant_frozenWithinBalance() public view {
        for (uint256 i = 0; i < handler.actorCount(); i++) {
            address a = handler.actors(i);
            assertLe(token.frozenTokens(a), token.balanceOf(a));
        }
    }

    /// @notice Transferable balance never exceeds the raw balance.
    function invariant_transferableLeBalance() public view {
        for (uint256 i = 0; i < handler.actorCount(); i++) {
            address a = handler.actors(i);
            assertLe(token.transferableBalanceOf(a), token.balanceOf(a));
        }
    }

    /// @notice A fully frozen wallet can never move anything.
    function invariant_fullyFrozenHasNoTransferable() public view {
        for (uint256 i = 0; i < handler.actorCount(); i++) {
            address a = handler.actors(i);
            if (token.frozen(a)) {
                assertEq(token.transferableBalanceOf(a), 0);
            }
        }
    }

    /// @notice A wallet cannot send more than its transferable balance.
    function invariant_canTransferRespectsFreeze() public view {
        for (uint256 i = 0; i < handler.actorCount(); i++) {
            address a = handler.actors(i);
            uint256 t = token.transferableBalanceOf(a);
            if (token.frozen(a) || t == 0) {
                assertFalse(token.canTransfer(a, probe, 1));
            } else {
                assertTrue(token.canTransfer(a, probe, t));
                assertFalse(token.canTransfer(a, probe, t + 1));
            }
        }
    }
}
