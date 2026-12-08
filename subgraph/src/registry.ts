import {BigInt, Bytes} from "@graphprotocol/graph-ts";
import {
    AssetMinted,
    AssetMatured,
    AssetSettled,
    AssetDefaulted,
} from "../generated/ReceivableRegistry/ReceivableRegistry";
import {Asset, LifecycleEvent} from "../generated/schema";

function eventId(txHash: Bytes, logIndex: BigInt): string {
    return txHash.toHexString() + "-" + logIndex.toString();
}

function lifecycle(
    txHash: Bytes,
    logIndex: BigInt,
    kind: string,
    tokenId: BigInt,
    amount: BigInt | null,
    ts: BigInt,
    block: BigInt
): void {
    let ev = new LifecycleEvent(eventId(txHash, logIndex));
    ev.asset = tokenId.toString();
    ev.tokenId = tokenId;
    ev.kind = kind;
    ev.amount = amount;
    ev.timestamp = ts;
    ev.blockNumber = block;
    ev.save();
}

export function handleAssetMinted(event: AssetMinted): void {
    let asset = new Asset(event.params.tokenId.toString());
    asset.assetId = event.params.assetId;
    asset.originator = event.transaction.from;
    asset.faceValue = event.params.faceValue;
    asset.maturity = BigInt.fromI32(event.params.maturity.toI32());
    asset.metadataURI = "";
    asset.mintedAtBlock = event.block.number;
    asset.mintedAtTimestamp = event.block.timestamp;
    asset.matured = false;
    asset.settled = false;
    asset.defaulted = false;
    asset.principalDeployed = BigInt.fromI32(0);
    asset.defaultLoss = BigInt.fromI32(0);
    asset.defaultAbsorbed = BigInt.fromI32(0);
    asset.save();

    lifecycle(
        event.transaction.hash,
        event.logIndex,
        "MINTED",
        event.params.tokenId,
        event.params.faceValue,
        event.block.timestamp,
        event.block.number
    );
}

export function handleAssetMatured(event: AssetMatured): void {
    let asset = Asset.load(event.params.tokenId.toString());
    if (asset == null) return;
    asset!.matured = true;
    asset!.save();
    lifecycle(
        event.transaction.hash,
        event.logIndex,
        "MATURED",
        event.params.tokenId,
        null,
        event.block.timestamp,
        event.block.number
    );
}

export function handleAssetSettled(event: AssetSettled): void {
    let asset = Asset.load(event.params.tokenId.toString());
    if (asset == null) return;
    asset!.settled = true;
    asset!.save();
    lifecycle(
        event.transaction.hash,
        event.logIndex,
        "SETTLED",
        event.params.tokenId,
        null,
        event.block.timestamp,
        event.block.number
    );
}

export function handleAssetDefaulted(event: AssetDefaulted): void {
    let asset = Asset.load(event.params.tokenId.toString());
    if (asset == null) return;
    asset!.defaulted = true;
    asset!.save();
    lifecycle(
        event.transaction.hash,
        event.logIndex,
        "DEFAULTED",
        event.params.tokenId,
        null,
        event.block.timestamp,
        event.block.number
    );
}
