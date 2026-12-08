import {BigInt, Bytes} from "@graphprotocol/graph-ts";
import {RepaymentDistributed} from "../generated/DistributionWaterfall/DistributionWaterfall";
import {Distribution, LifecycleEvent, Vault} from "../generated/schema";

export function handleRepaymentDistributed(event: RepaymentDistributed): void {
    let id = event.transaction.hash.toHexString() + "-" + event.logIndex.toString();

    let dist = new Distribution(id);
    dist.asset = event.params.tokenId.toString();
    dist.tokenId = event.params.tokenId;
    dist.fee = event.params.fee;
    dist.principal = event.params.principal;
    dist.yieldAmount = event.params.yieldAmount;
    dist.residual = event.params.residual;
    dist.timestamp = event.block.timestamp;
    dist.save();

    let vault = Vault.load("vault");
    if (vault != null) {
        vault!.totalFees = vault!.totalFees.plus(event.params.fee);
        vault!.save();
    }

    let ev = new LifecycleEvent(id);
    ev.asset = event.params.tokenId.toString();
    ev.tokenId = event.params.tokenId;
    ev.kind = "DISTRIBUTED";
    ev.amount = event.params.fee
    .plus(event.params.principal)
    .plus(event.params.yieldAmount)
    .plus(event.params.residual);
    ev.timestamp = event.block.timestamp;
    ev.blockNumber = event.block.number;
    ev.save();
}
