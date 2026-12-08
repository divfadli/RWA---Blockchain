import {BigInt, Bytes, Address} from "@graphprotocol/graph-ts";
import {
    Deposit,
    Withdraw,
    CapitalDeployed,
    RepaymentReceived,
    DefaultRecorded,
    WithdrawRequested,
    WithdrawFulfilled,
    WithdrawRequestCancelled,
    FirstLossFunded,
    FundingVault,
} from "../generated/FundingVault/FundingVault";
import {Vault, Position, RedemptionRequest, LifecycleEvent, Asset} from "../generated/schema";

function vaultId(): string {
    // Single vault instance addressed by the datasource address.
    return "vault";
}

function eventId(txHash: Bytes, logIndex: BigInt): string {
    return txHash.toHexString() + "-" + logIndex.toString();
}

function loadVault(event: Deposit): Vault {
    let vault = Vault.load(vaultId());
    if (vault == null) {
        vault = new Vault(vaultId());
        // Read the settlement asset straight from the contract on first sight.
        vault.asset = FundingVault.bind(event.address).asset();
        vault.totalDeposited = BigInt.fromI32(0);
        vault.totalWithdrawn = BigInt.fromI32(0);
        vault.totalDeployed = BigInt.fromI32(0);
        vault.totalRepaidPrincipal = BigInt.fromI32(0);
        vault.totalYield = BigInt.fromI32(0);
        vault.totalFees = BigInt.fromI32(0);
        vault.totalDefaults = BigInt.fromI32(0);
        vault.totalAbsorbed = BigInt.fromI32(0);
        vault.firstLossFunded = BigInt.fromI32(0);
    }
    return vault!;
}

function loadPosition(holder: Address): Position {
    let id = vaultId() + "-" + holder.toHexString();
    let pos = Position.load(id);
    if (pos == null) {
        pos = new Position(id);
        pos.vault = vaultId();
        pos.holder = holder;
        pos.shares = BigInt.fromI32(0);
        pos.assetsDeposited = BigInt.fromI32(0);
        pos.assetsWithdrawn = BigInt.fromI32(0);
        pos.sharesQueued = BigInt.fromI32(0);
    }
    return pos!;
}

export function handleDeposit(event: Deposit): void {
    let vault = loadVault(event);
    vault.totalDeposited = vault.totalDeposited.plus(event.params.assets);
    vault.save();

    let pos = loadPosition(event.params.owner);
    pos.shares = pos.shares.plus(event.params.shares);
    pos.assetsDeposited = pos.assetsDeposited.plus(event.params.assets);
    pos.save();
}

export function handleWithdraw(event: Withdraw): void {
    let vault = Vault.load(vaultId());
    if (vault != null) {
        vault!.totalWithdrawn = vault!.totalWithdrawn.plus(event.params.assets);
        vault!.save();
    }

    let id = vaultId() + "-" + event.params.owner.toHexString();
    let pos = Position.load(id);
    if (pos == null) return;

    let shares = event.params.shares;
    pos.shares = pos.shares.gt(shares) ? pos.shares.minus(shares) : BigInt.fromI32(0);
    pos.assetsWithdrawn = pos.assetsWithdrawn.plus(event.params.assets);
    pos.save();
}

export function handleCapitalDeployed(event: CapitalDeployed): void {
    let vault = Vault.load(vaultId());
    if (vault == null) return;
    vault!.totalDeployed = vault!.totalDeployed.plus(event.params.amount);
    vault!.save();

    let asset = Asset.load(event.params.tokenId.toString());
    if (asset != null) {
        asset!.principalDeployed = asset!.principalDeployed.plus(event.params.amount);
        asset!.save();
    }

    let ev = new LifecycleEvent(eventId(event.transaction.hash, event.logIndex));
    ev.asset = event.params.tokenId.toString();
    ev.tokenId = event.params.tokenId;
    ev.kind = "DEPLOYED";
    ev.amount = event.params.amount;
    ev.timestamp = event.block.timestamp;
    ev.blockNumber = event.block.number;
    ev.save();
}

export function handleRepaymentReceived(event: RepaymentReceived): void {
    let vault = Vault.load(vaultId());
    if (vault == null) return;
    vault!.totalRepaidPrincipal = vault!.totalRepaidPrincipal.plus(event.params.principal);
    vault!.totalYield = vault!.totalYield.plus(event.params.yieldAmount);
    // Deployed capital for this asset is reduced by the principal returned.
    vault!.totalDeployed = vault!.totalDeployed.gt(event.params.principal)
        ? vault!.totalDeployed.minus(event.params.principal)
        : BigInt.fromI32(0);
    vault!.save();

    let asset = Asset.load(event.params.tokenId.toString());
    if (asset != null) {
        asset!.principalDeployed = asset!.principalDeployed.gt(event.params.principal)
            ? asset!.principalDeployed.minus(event.params.principal)
            : BigInt.fromI32(0);
        asset!.save();
    }

    let ev = new LifecycleEvent(eventId(event.transaction.hash, event.logIndex));
    ev.asset = event.params.tokenId.toString();
    ev.tokenId = event.params.tokenId;
    ev.kind = "REPAID";
    ev.amount = event.params.principal.plus(event.params.yieldAmount);
    ev.timestamp = event.block.timestamp;
    ev.blockNumber = event.block.number;
    ev.save();
}

export function handleDefaultRecorded(event: DefaultRecorded): void {
    let vault = Vault.load(vaultId());
    if (vault == null) return;
    vault!.totalDeployed = vault!.totalDeployed.gt(event.params.loss)
        ? vault!.totalDeployed.minus(event.params.loss)
        : BigInt.fromI32(0);
    vault!.totalDefaults = vault!.totalDefaults.plus(event.params.loss);
    vault!.totalAbsorbed = vault!.totalAbsorbed.plus(event.params.absorbed);
    vault!.save();

    let asset = Asset.load(event.params.tokenId.toString());
    if (asset != null) {
        asset!.principalDeployed = BigInt.fromI32(0);
        asset!.defaultLoss = event.params.loss;
        asset!.defaultAbsorbed = event.params.absorbed;
        asset!.save();
    }
}

export function handleWithdrawRequested(event: WithdrawRequested): void {
    // "<txHash>-<index>" matches the fulfill/cancel events, which carry the same index.
    let rid = event.transaction.hash.toHexString() + "-" + event.params.index.toString();
    let req = new RedemptionRequest(rid);
    req.vault = vaultId();
    req.owner = event.params.owner;
    req.shares = event.params.shares;
    req.fulfilledShares = BigInt.fromI32(0);
    req.assetsReceived = BigInt.fromI32(0);
    req.requestedAtTimestamp = event.block.timestamp;
    req.completed = false;
    req.cancelled = false;
    req.save();

    let pos = loadPosition(event.params.owner);
    pos.sharesQueued = pos.sharesQueued.plus(event.params.shares);
    pos.save();
}

export function handleWithdrawFulfilled(event: WithdrawFulfilled): void {
    // Link the fill to its request by index (exact, not best-effort).
    let rid = event.transaction.hash.toHexString() + "-" + event.params.index.toString();
    let req = RedemptionRequest.load(rid);
    if (req != null) {
        req!.fulfilledShares = req!.fulfilledShares.plus(event.params.shares);
        req!.assetsReceived = req!.assetsReceived.plus(event.params.assets);
        if (req!.fulfilledShares.ge(req!.shares)) {
            req!.completed = true;
        }
        req!.save();
    }

    let pos = loadPosition(event.params.owner);
    pos.sharesQueued = pos.sharesQueued.gt(event.params.shares)
        ? pos.sharesQueued.minus(event.params.shares)
        : BigInt.fromI32(0);
    pos.shares = pos.shares.gt(event.params.shares) ? pos.shares.minus(event.params.shares) : BigInt.fromI32(0);
    pos.assetsWithdrawn = pos.assetsWithdrawn.plus(event.params.assets);
    pos.save();
}

export function handleFirstLossFunded(event: FirstLossFunded): void {
    let vault = Vault.load(vaultId());
    if (vault == null) return;
    vault!.firstLossFunded = vault!.firstLossFunded.plus(event.params.amount);
    vault!.save();
}

export function handleWithdrawRequestCancelled(event: WithdrawRequestCancelled): void {
    // Mark the request cancelled so it drops out of the "pending" query.
    let rid = event.transaction.hash.toHexString() + "-" + event.params.index.toString();
    let req = RedemptionRequest.load(rid);
    if (req != null) {
        req!.cancelled = true;
        req!.completed = true; // no longer pending
        req!.save();
    }

    // The holder reclaimed un-filled escrowed shares.
    let pos = loadPosition(event.params.owner);
    pos.sharesQueued = pos.sharesQueued.gt(event.params.shares)
        ? pos.sharesQueued.minus(event.params.shares)
        : BigInt.fromI32(0);
    pos.shares = pos.shares.plus(event.params.shares);
    pos.save();
}
