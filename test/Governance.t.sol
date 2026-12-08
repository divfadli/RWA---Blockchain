// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {FundingVault} from "../src/FundingVault.sol";
import {MockERC20} from "../src/mocks/MockERC20.sol";
import {ReceivaToken} from "../src/token/ReceivaToken.sol";
import {ModularCompliance} from "../src/ModularCompliance.sol";
import {MockIdentityRegistry} from "../src/mocks/MockIdentityRegistry.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IIdentityRegistry} from "../src/interfaces/IIdentityRegistry.sol";

/**
 * @notice Covers the governance handover: admin contracts are two-step Ownable, so a
 *         handover to a timelock/multisig cannot silently land on the wrong address,
 *         and the previous owner loses admin rights once the new owner accepts.
 */
contract GovernanceTest is Test {
    FundingVault vault;
    ReceivaToken token;
    ModularCompliance compliance;

    address owner = address(this);
    address timelock = makeAddr("timelock");

    function setUp() public {
        vault = new FundingVault(IERC20(address(new MockERC20("USD", "USD"))), owner);
        compliance = new ModularCompliance(owner);
        token = new ReceivaToken(
            "Receiva Participation", "rcvRWA", owner, IIdentityRegistry(address(new MockIdentityRegistry())), compliance
        );
        compliance.bindToken(address(token));
    }

    function test_adminIsTwoStepOwnable() public {
        // Starting a transfer does NOT move ownership: the new owner must accept.
        vault.transferOwnership(timelock);
        assertEq(vault.owner(), owner, "owner must not change before acceptance");
        assertEq(vault.pendingOwner(), timelock, "pending owner not recorded");

        vm.prank(timelock);
        vault.acceptOwnership();
        assertEq(vault.owner(), timelock, "ownership not accepted");
        assertEq(vault.pendingOwner(), address(0), "pending owner not cleared");
    }

    function test_everyAdminContractIsTwoStep() public view {
        // A single-step contract would let a typo take the system down.
        assertEq(vault.pendingOwner(), address(0), "vault is not two-step");
        assertEq(token.pendingOwner(), address(0), "token is not two-step");
        assertEq(compliance.pendingOwner(), address(0), "compliance is not two-step");
    }

    function test_transferToWrongOwnerIsRecoverable() public {
        // A typo'd destination is recoverable: the old owner simply re-points the handover.
        vault.transferOwnership(makeAddr("typo"));
        assertEq(vault.owner(), owner, "owner must not change");
        vault.transferOwnership(timelock);
        assertEq(vault.pendingOwner(), timelock, "handover not re-pointed");
    }

    function test_onlyPendingOwnerCanAccept() public {
        vault.transferOwnership(timelock);

        vm.prank(makeAddr("intruder"));
        vm.expectRevert();
        vault.acceptOwnership();

        vm.prank(timelock);
        vault.acceptOwnership();
        assertEq(vault.owner(), timelock);
    }

    function test_oldOwnerLosesAdminRightsAfterHandover() public {
        vault.transferOwnership(timelock);
        vm.prank(timelock);
        vault.acceptOwnership();

        // The previous owner can no longer configure the vault.
        vm.expectRevert();
        vault.setReserveOracle(makeAddr("por"));

        // The new owner can.
        vm.prank(timelock);
        vault.setReserveOracle(address(0));
    }
}
