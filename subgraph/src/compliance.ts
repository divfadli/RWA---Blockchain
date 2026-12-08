import {BigInt, Bytes} from "@graphprotocol/graph-ts";
import {
    Frozen,
    TokensFrozen,
    TokensUnfrozen,
    RecoverySuccess,
    AgentAdded,
    ForcedTransfer,
} from "../generated/ReceivaToken/ReceivaToken";
import {ComplianceEvent, FrozenWallet} from "../generated/schema";

function eventId(txHash: Bytes, logIndex: BigInt): string {
    return txHash.toHexString() + "-" + logIndex.toString();
}

export function handleFrozen(event: Frozen): void {
    let ev = new ComplianceEvent(eventId(event.transaction.hash, event.logIndex));
    ev.kind = "FROZEN";
    ev.wallet = event.params.wallet;
    ev.frozen = event.params.frozen;
    ev.timestamp = event.block.timestamp;
    ev.save();

    let fw = FrozenWallet.load(event.params.wallet.toHexString());
    if (fw == null) {
        fw = new FrozenWallet(event.params.wallet.toHexString());
    }
    fw!.frozen = event.params.frozen;
    fw!.updatedAtTimestamp = event.block.timestamp;
    fw!.save();
}

export function handleTokensFrozen(event: TokensFrozen): void {
    let ev = new ComplianceEvent(eventId(event.transaction.hash, event.logIndex));
    ev.kind = "TOKENS_FROZEN";
    ev.wallet = event.params.wallet;
    ev.amount = event.params.amount;
    ev.timestamp = event.block.timestamp;
    ev.save();
}

export function handleTokensUnfrozen(event: TokensUnfrozen): void {
    let ev = new ComplianceEvent(eventId(event.transaction.hash, event.logIndex));
    ev.kind = "TOKENS_UNFROZEN";
    ev.wallet = event.params.wallet;
    ev.amount = event.params.amount;
    ev.timestamp = event.block.timestamp;
    ev.save();
}

export function handleRecoverySuccess(event: RecoverySuccess): void {
    let ev = new ComplianceEvent(eventId(event.transaction.hash, event.logIndex));
    ev.kind = "RECOVERY";
    ev.wallet = event.params.lostWallet;
    ev.to = event.params.newWallet;
    ev.timestamp = event.block.timestamp;
    ev.save();
}

export function handleAgentAdded(event: AgentAdded): void {
    let ev = new ComplianceEvent(eventId(event.transaction.hash, event.logIndex));
    ev.kind = "AGENT_ADDED";
    ev.wallet = event.params.agent;
    ev.timestamp = event.block.timestamp;
    ev.save();
}

export function handleForcedTransfer(event: ForcedTransfer): void {
    let ev = new ComplianceEvent(eventId(event.transaction.hash, event.logIndex));
    ev.kind = "FORCED_TRANSFER";
    ev.from = event.params.from;
    ev.to = event.params.to;
    ev.amount = event.params.amount;
    ev.timestamp = event.block.timestamp;
    ev.save();
}
