// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console2} from "forge-std/Script.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";

/**
 * @title TransferOwnership
 * @notice Hands every admin role of the deployed stack to a timelock or multisig.
 *
 * Why this script exists
 * ----------------------
 * Every admin contract is `Ownable2Step`, so `transferOwnership` only *starts* the
 * handover: the new owner must call `acceptOwnership()`. That is deliberate — a typo in
 * the destination leaves the old owner in charge instead of bricking the system.
 *
 * Usage (the deployer key must still be the current owner):
 *   PRIVATE_KEY=$DEPLOYER_KEY \
 *   NEW_OWNER=$TIMELOCK_OR_MULTISIG \
 *   OWNED_CONTRACTS=0xaaa,0xbbb,0xccc \
 *   forge script script/TransferOwnership.s.sol --rpc-url $SEPOLIA_RPC_URL --broadcast -vv
 *
 * Then, from the timelock/multisig (a Safe proposal, a timelock `schedule`+`execute`, ...),
 * call `acceptOwnership()` on each address.
 *
 * Note on `msg.sender`: the transfers are sent from the broadcasting account inside
 * `run()`. They are NOT routed through a helper on this contract, because a helper would
 * make `msg.sender` the script contract — which owns nothing.
 *
 * NOT audit-ready — testnet operations template only.
 */
contract TransferOwnership is Script {
    /// @notice Read the addresses from env and start the two-step handover.
    function run() external {
        address newOwner = vm.envAddress("NEW_OWNER");
        address[] memory owned = vm.envAddress("OWNED_CONTRACTS", ",");
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(pk);

        require(newOwner != address(0), "HANDOVER: zero new owner");
        require(owned.length > 0, "HANDOVER: no contracts");

        vm.startBroadcast(pk);
        for (uint256 i = 0; i < owned.length; i++) {
            address target = owned[i];
            require(target != address(0), "HANDOVER: zero contract");
            require(Ownable(target).owner() == deployer, "HANDOVER: caller is not owner");
            require(deployer != newOwner, "HANDOVER: already owned");

            Ownable2Step(target).transferOwnership(newOwner);
            console2.log("handover started:", target);
        }
        vm.stopBroadcast();

        console2.log("pending owner (must call acceptOwnership):", newOwner);
    }
}
