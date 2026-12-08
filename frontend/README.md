# Receiva Frontend

A minimal wagmi + viem + React dashboard that reads live state **onchain** and indexed
history from the **subgraph**. It completes the end-to-end demo loop.

> **Not audit-ready.** Testnet demonstration only.

## What it shows

- **Vault** — NAV, idle capital, deployed, **first-loss reserve**, attested reserves (PoR), coverage %.
- **Your position** — shares, **max withdrawable now**; approve → deposit; request withdrawal (queued); process the queue.
- **My queue** — your pending redemption requests, each **cancellable** to recover un-filled shares.
- **Receivables** — indexed assets with face value, deployed principal, maturity, and status pill.
- **Redemption queue** — who is waiting, how much, and completion state.
- **Vault totals (indexed)** — deposited / withdrawn / principal repaid / yield / fees / defaults / absorbed.

Live values come from contract reads (`useReadContract`); historical/aggregate values come
from the subgraph (`useQuery` → GraphQL).

## Setup

```bash
cd frontend
npm install
npm run dev        # http://localhost:5173
```

## Configure

Edit `src/config.ts`:

| Field | What to set |
|---|---|
| `addresses.*` | addresses from your deployment (`docs/DEPLOY.md`) |
| `subgraphUrl` | your deployed subgraph query endpoint (`subgraph/README.md`) |
| `usdc` | settlement token (defaults to Sepolia USDC) |

Without deployment addresses and a subgraph endpoint, the UI renders but reads return
zero/empty — that is expected.

## Scripts

```bash
npm run dev        # dev server
npm run typecheck  # tsc --noEmit (verified green)
npm run build      # production bundle -> dist/ (verified green)
```

## Design notes

- **Reads onchain, aggregates on the subgraph.** The contract is the source of truth for
  balances; the subgraph supplies history and rollups the chain does not store.
- **Queue-aware withdrawals.** Deposits redeem instantly; exits go through
  `requestWithdraw` because an immediate redeem reverts while capital is deployed.
- **No wallet-key handling** — connection is injected-wallet only; the app never sees keys.
