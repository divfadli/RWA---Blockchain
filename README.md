# Receiva — Onchain RWA MVP

A permissioned **Real-World Asset (RWA)** MVP on the Ethereum ecosystem: verified
trade receivables tokenized as compliant assets, funded by an ERC-4626 stablecoin
vault, and settled through an onchain distribution waterfall.

> **NOT audit-ready.** This is an MVP scaffold for testnet work. Any mainnet
> pilot requires a third-party audit first.

## What's here

| Contract | Standard | Job |
|---|---|---|
| `src/token/ReceivaToken.sol` | ERC-3643 (subset) | Permissioned security token: identity + compliance on every transfer and mint; freeze (full + partial), recovery, forced transfer, ERC-165, optional reserve-gated issuance |
| `src/ModularCompliance.sol` | ERC-3643 (subset) | Aggregates restriction modules; answers `canTransfer`, fires hooks |
| `src/ReceivableRegistry.sol` | ERC-721 | Mint one receivable per tokenId, gated by oracle attestation; maturity lifecycle |
| `src/MaturityKeeper.sol` | — | Chainlink Automation trigger: flags receivables past maturity |
| `src/FundingVault.sol` | ERC-4626 | Pool stablecoin, deploy capital, reflect repayment into NAV, pro-rata redemption queue (**cancellable**), reserve-gated lending, first-loss buffer |
| `src/DistributionWaterfall.sol` | — | Ordered split: fee → senior principal+interest → residual |
| `src/ComplianceModules.sol` | — | ERC-3643 restriction modules (country / accreditation / lockup / max-holders / max-balance) |
| `src/ChainlinkAttestor.sol` | — | Chainlink Functions attestation store (invoice / debtor / repayment) |
| `src/ProofOfReserve.sol` | — | Chainlink PoR-style feed: attested reserves, freshness + coverage checks |
| `src/PriceOracle.sol` | — | Chainlink Data Feeds: FX/price conversion for multi-currency assets |
| `src/CCIPRepaymentReceiver.sol` | — | Chainlink CCIP: accepts cross-chain repayments, drives the waterfall |
| `src/TREXIdentityAdapter.sol` | — | Migration bridge: a Tokeny T-REX `IdentityRegistry` → the MVP's `IIdentityRegistry` |
| `src/mocks/*` | — | Test doubles (identity registry, attestor, USDC) — **not for production** |

`ReceivaToken` + `ModularCompliance` implement the ERC-3643 **MVP subset** so
compliance is actually enforced onchain. The full T-REX suite adds recovery,
partition and richer agent roles — use it for production. The `IdentityRegistry`
is the T-REX (ERC-3643) / ONCHAINID registry; wire it via `IDENTITY_REGISTRY`.

## Architecture

```mermaid
flowchart TB
    SME[SME / Originator] -->|Invoice + docs| Platform[Platform & KYC]
    Oracle[Chainlink Functions] --> Attestor[ChainlinkAttestor]
    Attestor -->|attestation| Registry[ReceivableRegistry ERC-721]
    Investors[Investors] -->|USDC deposit| Vault[FundingVault ERC-4626]
    Vault -->|deploy capital| SME
    Debtor[Debtor] -->|repayment| Waterfall[DistributionWaterfall]
    Waterfall -->|principal + yield| Vault
    Waterfall -->|residual| SME
    Registry -.asset.-> Vault
    Token[ERC-3643 Permissioned Token] -.shares.-> Vault
    Token -.-> Compliance[ModularCompliance + Modules]
```

## Quickstart

```bash
# 1. Install Foundry (https://book.getfoundry.sh/getting-started/installation)
forge --version

# 2. Install dependencies
forge install foundry-rs/forge-std
forge install OpenZeppelin/openzeppelin-contracts

# 3. Build + test
forge build
forge test -vv

# 4. Full end-to-end demo in ONE command (deploy + lifecycle, no funds needed)
anvil --port 8546 &
PRIVATE_KEY=0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80 \
forge script script/Demo.s.sol --rpc-url http://127.0.0.1:8546 --broadcast

# 5. Or deploy only, against a mock stack
PRIVATE_KEY=0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80 \
USE_MOCK_IDENTITY=true USE_MOCK_USDC=true \
forge script script/Deploy.s.sol --rpc-url http://127.0.0.1:8546 --broadcast

# 6. Configure + deploy to Sepolia
cp .env.example .env      # fill PRIVATE_KEY, SEPOLIA_RPC_URL, USDC_ADDRESS, IDENTITY_REGISTRY
forge script script/Deploy.s.sol --rpc-url $SEPOLIA_RPC_URL --broadcast --verify
```

On Windows, run the same commands in Git Bash / WSL, or use the PowerShell

equivalents (`Copy-Item .env.example .env`). See `docs/DEPLOY.md` for the full runbook
(post-deploy configuration, verification, known constraints) and
`docs/DEPLOY-TESTNET.md` for the first-real-testnet checklist (lookup table for the
external values, read-back commands, ownership handover, known failure modes).

## End-to-end flow (see `test/Lifecycle.t.sol`)

1. Oracle attests an invoice (face value, maturity).
2. `ReceivableRegistry` mints the asset NFT to the originator.
3. Investor deposits USDC into `FundingVault` (ERC-4626 shares).
4. Vault deploys discounted capital to the originator.
5. On maturity, the debtor repays into `DistributionWaterfall`.
6. Waterfall pays fee → senior principal + yield to the vault → residual to originator.

## Design rules

- **Compliance is in the token layer** — transfer restrictions live in ERC-3643
  `ModularCompliance` modules, never in an offchain allowlist.
- **One job per contract** — registry mints, vault funds, waterfall distributes.
- **Named oracle triggers** — every oracle use names the Chainlink service + trigger.
- **The token is a legal claim** — backed by an SPV/title holder, not a synthetic.

## Testing

| Suite | What it covers |
|---|---|
| `test/Lifecycle.t.sol` | End-to-end: attest → mint → fund → deploy → repay → settle; default; pro-rata queue |
| `test/ReceivaToken.t.sol` | Identity + compliance on transfer **and** mint; caps; reserve-gated issuance; **partial freeze, recovery, ERC-165** |
| `test/Compliance.t.sol` | Each restriction module in isolation |
| `test/WaterfallFuzz.t.sol` | **Property-based fuzz** — exact money conservation across arbitrary splits |
| `test/ProofOfReserve.t.sol` | Attestation, freshness window, backing, coverage |
| `test/PriceOracle.t.sol` | Data-Feed FX conversion, inverse rates, staleness, decimals |
| `test/CCIPRepaymentReceiver.t.sol` | Cross-chain repayment: router/sender gating, replay, bridged-amount check |
| `test/VaultReserve.t.sol` | Lending gated on attested reserves |
| `test/VaultViews.t.sol` | ERC-4626 view conformance: `maxWithdraw`/`maxRedeem` never overstate |
| `test/FirstLoss.t.sol` | First-loss buffer absorbs defaults before senior NAV |
| `test/WithdrawCancel.t.sol` | Redeemers can cancel queued requests and recover un-filled shares |
| `test/MaturityKeeper.t.sol` | Automation flags assets past maturity; skips settled/defaulted |
| `test/VaultInvariants.t.sol` | **Stateful fuzz** — vault accounting invariants across random call sequences |
| `test/TokenInvariants.t.sol` | **Stateful fuzz** — token freeze/recovery invariants across random call sequences |
| `test/TREXMigration.t.sol` | Executes the T-REX migration path through the adapter, incl. ONCHAINID-claim accreditation |
| `test/ChainlinkAttestor.t.sol` | Real Functions path: request encoding, router-gated fulfillment, replay, malformed/DON-error handling |
| `test/Governance.t.sol` | Two-step ownership handover to a timelock/multisig |
| `test/Deploy.t.sol` | Runs `Deploy.deploy()` and asserts every contract is wired correctly |
| `test/Fork.t.sol` | Deploys against real Sepolia USDC (auto-skips without `SEPOLIA_RPC_URL`) |

```bash
forge test                                   # unit + integration
forge test --match-contract VaultInvariantTest   # stateful invariants
forge test --match-contract SepoliaForkTest --fork-url $SEPOLIA_RPC_URL
```

The invariant suite asserts, after any sequence of deposits/deploys/repayments/queue
ops: escrow == queued shares, deployed ≤ fresh reserves, USDC is conserved, and queued
shares never exceed supply.

CI runs all of the above on every push/PR — see `.github/workflows/ci.yml`.

## Static analysis

`forge lint --deny warnings` is a **gate**: the tree is lint-clean (0 warnings across
`src/`, `test/`, and `script/`), and CI fails on any new finding. Suppressions are inline
(`// forge-lint: disable-next-line(<rule>)`) and each one carries a comment explaining why
the pattern is intentional — a suppression without a reason is treated as a defect.

Two lint findings were fixed in code rather than suppressed:

- `MaturityKeeper.performUpkeep` now enforces `count <= batchSize`. The comment claimed the
  work was bounded, but nothing enforced it — a caller could pass a huge `performData` and
  burn an unbounded amount of gas.
- `MaturityKeeper` emits `Matured` *before* `markMatured`, so the log cannot be reordered
  relative to the state change even if the registry re-enters.

The remaining suppressions are policy or design facts, not bugs: maturity/lockup/staleness
comparisons against `block.timestamp`, one external call per compliance module (that is what
a pluggable aggregator does), no-op post-transfer hooks on decision-only modules, and events
that report a value computed *after* an external call (vault settlement, freeze-ledger clamp).


## Indexing

`subgraph/` indexes the onchain flow (assets + lifecycle, vault positions, the redemption
queue, distributions, reserve snapshots, compliance events) so the transparency claim is
queryable. See `subgraph/README.md`. `npm run codegen && npm run build` are verified green.

## Frontend

`frontend/` is a wagmi + viem + React dashboard that reads live state onchain and indexed
history from the subgraph (vault stats, receivables, redemption queue, PoR coverage).
See `frontend/README.md`. `npm run typecheck` and `npm run build` are verified green.

## Audit

- `docs/REVIEW.md` — internal self-review (all findings closed).
- `docs/REVIEW-2.md` — second review after CCIP; found + fixed a high-severity receiver bug.
- `docs/REVIEW-3.md` — third review after the ERC-3643 conformance work; found + fixed freeze/recovery/burn issues.
- `docs/REVIEW-4.md` — fourth review (T-REX migration); found the silent stale-module trap.
- `docs/TOOLKIT-REVIEW.md` — the bundled skill templates, **actually compiled**; found + fixed a broken
  Chainlink dependency, an incompatible attestor pair, and deploy-script defects.
- `docs/ERC3643-CONFORMANCE.md` — what of ERC-3643 is implemented vs. deferred to T-REX.
- `docs/AUDIT.md` — third-party **audit handoff**: scope, focus areas, known limitations,
  test evidence, and questions for the auditor.

## Caveats

- Mocks (`src/mocks/*`) are **test-only**.
- `ChainlinkAttestor` is a real `FunctionsClient`: requests go through the Functions router
  and only the router can deliver an attestation. The DON's JavaScript source is offchain, so
  the *correctness* of an attestation is only as good as that source and its subscription.
- `TREXIdentityAdapter` resolves accreditation from **ONCHAINID claims**. The operator
  fallback is opt-in, off by default, and reported per wallet by `accreditationSourceOf`.
- Every admin contract is `Ownable2Step`. The deployer is still the owner until
  `script/TransferOwnership.s.sol` runs **and** the timelock/multisig calls `acceptOwnership()`.
- Everything here is **not audit-ready** — see `docs/AUDIT.md` before any mainnet pilot.
