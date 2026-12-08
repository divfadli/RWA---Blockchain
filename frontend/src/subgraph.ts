import {CONFIG} from "./config";

/** Minimal typed GraphQL fetch (no codegen dependency). */
async function gql<T>(query: string, variables?: Record<string, unknown>): Promise<T> {
    const res = await fetch(CONFIG.subgraphUrl, {
        method: "POST",
        headers: {"Content-Type": "application/json"},
        body: JSON.stringify({query, variables}),
    });
    if (!res.ok) throw new Error(`Subgraph query failed: ${res.status}`);
    const json = (await res.json()) as {data?: T; errors?: {message: string}[]};
    if (json.errors?.length) throw new Error(json.errors[0].message);
    return json.data as T;
}

export interface Asset {
    id: string;
    assetId: string;
    originator: string;
    faceValue: string;
    maturity: string;
    principalDeployed: string;
    matured: boolean;
    settled: boolean;
    defaulted: boolean;
}

export interface Vault {
    totalDeposited: string;
    totalWithdrawn: string;
    totalDeployed: string;
    totalRepaidPrincipal: string;
    totalYield: string;
    totalFees: string;
    totalDefaults: string;
    totalAbsorbed: string;
    firstLossFunded: string;
}

export interface LifecycleEvent {
    kind: string;
    amount: string | null;
    timestamp: string;
}

export interface RedemptionRequest {
    owner: string;
    shares: string;
    fulfilledShares: string;
    assetsReceived: string;
    requestedAtTimestamp: string;
    completed: boolean;
    cancelled: boolean;
}

export interface ReserveSnapshot {
    answer: string;
    updatedAt: string;
}

const ASSETS = `{
  assets(first: 100, orderBy: mintedAtTimestamp, orderDirection: desc) {
    id assetId originator faceValue maturity principalDeployed matured settled defaulted
  }
}`;

const VAULT = `{
  vault(id: "vault") {
    totalDeposited totalWithdrawn totalDeployed totalRepaidPrincipal
    totalYield totalFees totalDefaults totalAbsorbed firstLossFunded
  }
}`;

const LIFECYCLE = `query($asset: ID!) {
  lifecycleEvents(where: { asset: $asset }, orderBy: timestamp, orderDirection: asc) {
    kind amount timestamp
  }
}`;

const QUEUE = `{
  redemptionRequests(where: { completed: false }, orderBy: requestedAtTimestamp, orderDirection: asc, first: 100) {
    owner shares fulfilledShares assetsReceived requestedAtTimestamp completed cancelled
  }
}`;

const RESERVES = `{
  reserveSnapshots(orderBy: updatedAt, orderDirection: desc, first: 10) { answer updatedAt }
}`;

export const api = {
    assets: () => gql<{assets: Asset[]}>(ASSETS).then((d) => d.assets),
    vault: () => gql<{vault: Vault | null}>(VAULT).then((d) => d.vault),
    lifecycle: (asset: string) =>
        gql<{lifecycleEvents: LifecycleEvent[]}>(LIFECYCLE, {asset}).then((d) => d.lifecycleEvents),
    queue: () => gql<{redemptionRequests: RedemptionRequest[]}>(QUEUE).then((d) => d.redemptionRequests),
    reserves: () => gql<{reserveSnapshots: ReserveSnapshot[]}>(RESERVES).then((d) => d.reserveSnapshots),
};
