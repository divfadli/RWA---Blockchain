# Subgraph — Receiva indexing

Indexes the onchain flow so the "transparency / auditability" promise is queryable:
receivables and their lifecycle, vault deposits/positions, the redemption queue,
waterfall distributions, reserve attestations, and compliance events.

> **Not audit-ready.** The subgraph is a read model; it is not a source of truth for
> legal or accounting purposes. See `../docs/AUDIT.md`.

## Layout

```
subgraph/
├── subgraph.yaml     # data sources + event handlers
├── schema.graphql    # entities (Asset, Vault, Position, RedemptionRequest, ...)
├── src/
│   ├── registry.ts    # mint / matured / settled / defaulted
│   ├── vault.ts       # deposit / withdraw / deploy / repay / default / queue / first-loss
│   ├── waterfall.ts   # ordered distributions
│   ├── reserve.ts     # Proof-of-Reserve snapshots
│   └── compliance.ts  # freeze / agent / forced transfer
├── abis/              # fill with `forge inspect <C> abi` output (see below)
└── package.json
```

## 1. Generate ABIs from the contracts

The manifest references `abis/*.json`. Produce them from the compiled contracts:

```bash
forge inspect ReceivableRegistry abi > subgraph/abis/ReceivableRegistry.json
forge inspect FundingVault      abi > subgraph/abis/FundingVault.json
forge inspect DistributionWaterfall abi > subgraph/abis/DistributionWaterfall.json
forge inspect ProofOfReserve    abi > subgraph/abis/ProofOfReserve.json
forge inspect ReceivaToken      abi > subgraph/abis/ReceivaToken.json
```

Event names/args in `subgraph.yaml` are derived from these ABIs.

## 2. Set the deployed addresses + start block

After deploying (`../docs/DEPLOY.md`), replace each `source.address` in `subgraph.yaml`
with the deployed address and set `startBlock` to the deploy block. Leaving the zero
address would index nothing.

## 3. Codegen + build

```bash
cd subgraph
npm install
npm run codegen     # generates typed bindings into ./generated
npm run build
```

## 4. Deploy

**Hosted Studio:**

```bash
graph auth --studio <DEPLOY_KEY>
npm run deploy:studio
```

**Local (graph-node + IPFS + Postgres):**

```bash
npm run create:local
npm run deploy:local
```

## Example queries

```graphql
# Portfolio dashboard: every open receivable and its funded principal
{
  assets(where: { settled: false, defaulted: false }) {
    id
    faceValue
    maturity
    principalDeployed
    originator
  }
}

# Vault health: capital, yield, defaults, and first-loss in one read
{
  vault(id: "vault") {
    totalDeposited
    totalDeployed
    totalRepaidPrincipal
    totalYield
    totalFees
    totalDefaults
    totalAbsorbed
    firstLossFunded
  }
}

# Audit trail for a single receivable
{
  lifecycleEvents(where: { asset: "1" }, orderBy: timestamp) {
    kind
    amount
    timestamp
  }
}

# Redemption queue: who is waiting and for how much
{
  redemptionRequests(where: { completed: false }, orderBy: requestedAtTimestamp) {
    owner
    shares
    fulfilledShares
    assetsReceived
  }
}

# Reserve history (proof of backing over time)
{
  reserveSnapshots(orderBy: updatedAt, orderDirection: desc, first: 10) {
    answer
    updatedAt
  }
}
```

## Notes

- Withdrawal events carry the queue **index**, so each `RedemptionRequest` is keyed
  `txHash-index` and fills/cancellations link to it **exactly** — no best-effort attribution.
  `completed` is set when fully filled; `cancelled` when the holder cancels.
- Decimals are token-native (USDC = 6); convert in the client, not the subgraph.
