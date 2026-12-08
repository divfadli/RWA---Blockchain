# Ethereum Architecture — Standards, Contracts, Oracles

## Token Standard Selection

| Standard | Use It For | Why |
|----------|-----------|-----|
| **ERC-3643 (T-REX)** | The compliant, permissioned security token (fund shares, notes, participations) | Onchain identity (ONCHAINID) + modular compliance built in; de-facto RWA security standard |
| **ERC-4626** | Tokenized yield-bearing vault / funding pool | Standardized deposit/withdraw/accounting; DeFi-composable |
| **ERC-721** | One unique asset (single invoice, single property, unique certificate) | Provenance, unique metadata, one-of-one legal doc |
| **ERC-1155** | Batches of homogeneous assets (invoices sharing a debtor/currency class) | Gas-efficient multi-token minting |
| **ERC-20** | Settlement asset (USDC, EURC) and plain fungible claims | Deep liquidity, tooling |
| **ERC-734 / ERC-735** | Decentralized identity + claims (ONCHAINID) | Backbone of ERC-3643 compliance |
| **ERC-2981** | Royalty / fee-on-transfer info (where applicable) | Standardized fee signalling |

> **The one rule:** the *compliant security token is ERC-3643*; ERC-4626 is the *pool*; ERC-20 is the *money*. Never let a bare ERC-20 pretend to be a permissioned security.

## Core Contract Responsibilities (one job each)

| Contract | Standard | Single Responsibility |
|----------|----------|-----------------------|
| `AssetRegistry` / `ReceivableRegistry` | ERC-721/1155 | Mint the real-world asset as a token, gated by oracle attestation; store metadata + IPFS doc pointer |
| `FundingVault` | ERC-4626 | Accept investor stablecoin, mint compliant shares, hold the senior claim, track NAV |
| `TrancheManager` | Custom | Split senior/mezzanine/junior; first-loss protection |
| `DistributionWaterfall` | Custom | Apply incoming repayment through an ordered waterfall |
| `Escrow` | Custom | Hold deployed capital until conditions precedent are met |
| `IdentityRegistry` | ERC-3643 | Store wallet → ONCHAINID mapping; verify claims |
| `ModularCompliance` | ERC-3643 | Run pluggable restriction modules on every transfer |
| `ClaimIssuers` / `TrustedIssuersRegistry` | ERC-735 | Authorized claim signing + topic registry |

## Compliance / Restriction Modules

- `CountryRestrictModule` — block sanctioned / disallowed jurisdictions.
- `AccreditationModule` — restrict to Reg D / qualified investors.
- `MaxHoldersModule` — cap total holders (regulatory exemptions).
- `MaxBalanceModule` — cap concentration per holder.
- `TransferLockModule` — enforce lockups / minimum holding periods.
- Agent roles: `ISSUER`, `AGENT` (whitelist/revoke), `TRANSFER_AGENT`, `PAUSER`.

## Oracle Integration (Chainlink)

| Service | Trigger / Source | Purpose |
|---------|------------------|---------|
| **Data Feeds** | Continuous | FX rates, ETH/USD, benchmark reference rates for pricing |
| **Functions** | On asset onboarding + repayment event | Fetch & verify invoice status, debtor credit, payment confirmation from ERP/bank; push signed result onchain |
| **Automation (Keepers)** | Maturity timestamp / NAV schedule | Trigger settlement, default handling, NAV updates || **Proof of Reserve** | Scheduled attestation | Auditor-signed proof outstanding assets ≥ tokens minted |
| **CCIP** | Cross-chain transfer request | Route liquidity/settlement across L2s |

### Proof-of-Reserve pattern (implemented in the MVP)

Expose reserves through a Chainlink `AggregatorV3Interface`-shaped contract so the
check is composable and no bespoke interface is invented:

- Store the latest attested reserve value + `updatedAt`; `updateReserves` is gated to
  an authorized updater (the Chainlink PoR feed forwarder / Functions DON).
- Add a **staleness window** (`maxAge`): reserves older than the window are treated as
  unbacked, so a stale attestation cannot silently pass.
- `isFullyBacked(outstanding)` compares reserves ≥ outstanding **and** requires freshness;
  feed it `token.totalSupply()` or `vault.totalAssets()`.
- `coverageBps(outstanding)` gives a capped coverage ratio for dashboards/monitoring.
- **Wire it into the vault as a lending gate:** before `deployCapital`, require
  `reserveOracle.isFullyBacked(totalDeployed + amount)` so the fund can never lend
  beyond the value of freshly attested offchain reserves.

## Money Flow (Distribution Waterfall — ordered)

1. Repayment received in stablecoin → `Escrow`.
2. Platform/servicing fee skimmed.
3. Senior principal + interest → `FundingVault` (NAV per share rises).
4. Mezzanine/junior tranche paid.
5. Residual → originator (if over-collateralized).
6. On default: first-loss buffer absorbs loss; defaulted asset token marked & auctioned.

## ERC-4626 Lending-Vault Traps (learned from building the MVP)

These bite every funding vault that lends capital out; getting them wrong breaks the
share price or bricks withdrawals:

- **Override `totalAssets()`.** A vault that moves assets out to borrowers must count
  outstanding deployed capital as an asset: `totalAssets = idle balance + totalDeployed()`.
  Using the default (idle balance only) collapses NAV the moment capital is deployed and
  mis-prices every share mint/redeem.
- **`freeCapital` = idle balance**, not `totalAssets - deployed` (which double-counts).
  Gate `deployCapital` on the idle balance so it cannot deploy funds that aren't there.
- **Charging a fee off gross shrinks the lender's claim.** Decide explicitly whether the
  fee comes out of the debtor's gross or the lender's yield; both are valid, but state it.
  A clean pattern: debtor's gross = servicing fee + principal + interest + residual.
- **Separate duties: the waterfall is not the vault owner.** Give the vault an authorized
  `settlement` role so the waterfall can post `onRepayment` without owning the vault.
- **Dedupe the funded-asset list** (`if (!isFunded[id]) push`) so repayment loops don't
  double-count.
- **Liquidity risk:** a withdrawal larger than the idle balance reverts while capital is
  deployed. Solve it with a redemption queue: escrow shares via `requestWithdraw`, then
  `processWithdrawQueue` fulfils requests as idle liquidity allows — and call it automatically
  at the end of `onRepayment` so repayments free queued investors.
- **Make the queue fair, not strict FIFO.** Plain FIFO lets a large early request absorb every
  released unit and starve later ones indefinitely. Distribute each round's idle liquidity
  **pro-rata by remaining shares** across all pending requests (track a `remaining` field and
  advance the head past fully-filled requests). This keeps the vault ERC-4626-compliant while
  avoiding both a hard revert on large exits and starvation.

## First-Loss Buffer (credit enhancement)

A senior-only vault means every default hits share holders. Add a first-loss reserve so
losses are absorbed before they reach NAV:

- Hold `firstLossReserve` as an **earmark**, not a separate contract: `totalAssets()` and
  `freeCapital()` must **exclude** it (`idle balance − reserve`), or the buffer inflates
  NAV and gets lent out.
- On default, draw down the reserve first; only the **remainder** socializes to senior NAV.
  Emit the loss *and* the absorbed amount so the split is auditable.
- Fund it explicitly (`fundFirstLoss`, pulling tokens in) and let the owner withdraw only the
  **idle** portion — never reserve that is implicitly backing deployed capital.
- Invariant to test: `firstLossReserve <= token.balanceOf(vault)` after *any* call sequence.

## Maturity Automation (Chainlink Automation)

Nothing matures by itself. A `MaturityKeeper` with the Chainlink Automation interface makes the
lifecycle self-driving:

- `checkUpkeep(...)` returns true while any asset is past maturity and still needs the transition;
  return `performData` describing a bounded window so gas is predictable.
- `performUpkeep(performData)` walks a **cursor** over asset ids and calls
  `registry.markMatured(id)` for due assets, then advances the cursor (wrapping at the end).
- The registry must expose `needsSettlement(id)` that returns false once an asset is **already
  matured, settled, or defaulted** — otherwise the keeper re-marks and reverts. Marking must be
  idempotent.
- Give the registry a `keeper` role so only the automation forwarder (or owner) can transition
  maturity; `markMatured` requires `block.timestamp >= maturity`.

## Data Feeds & FX Conversion (Chainlink Data Feeds)

Multi-currency receivables need valuation in the settlement currency. Wrap Chainlink
Data Feeds behind a `PriceOracle`:

- Use the real `AggregatorV3Interface` shape (`decimals()`, `latestRoundData`) so a
  production feed address drops in unchanged.
- Register a **feed per currency pair** (`base` → `quote`), and support the **inverse**
  pair so you do not need a feed for every direction.
- **Normalise decimals** — feeds differ (8 for FX, 18 for crypto); scale the answer to a
  canonical precision before mixing across pairs.
- Revert on **non-positive** or **stale** answers rather than returning a bad rate; add a
  staleness window (`maxAge`) like the PoR feed.
- Expose `rate(base, quote, scale)` and `convert(amount, base, quote)`; keep same-currency
  conversion as the identity.

## Cross-Chain Repayment (Chainlink CCIP)

A debtor on another chain can repay a receivable held here. Wrap CCIP in a receiver:

- Implement `IAny2EVMMessageReceiver.ccipReceive` and advertise it via **ERC-165**
  (`supportsInterface`), or the router will not deliver.
- **Trust nothing from the router's peer**: gate `ccipReceive` to the configured router,
  then whitelist the source **chain selector + sender**. Reject everything else.
- **De-duplicate `messageId`** — CCIP delivery is at-least-once; a replay must revert.
- Verify the **bridged token amount equals the payload's `gross`** before distributing, so
  a message cannot claim more than was actually delivered.
- Give the receiver an authorized `distributor` role on the waterfall instead of making it
  the owner — same separation-of-duties pattern as the settlement role on the vault.

## Diagram (render as Mermaid `flowchart`)

```mermaid
flowchart TB
    SME[SME / Originator] -->|Asset + docs| Platform[Platform & KYC]
    KYC[KYC/AML Provider] --> Platform
    Oracle[Chainlink: Feeds/Functions/Automation/PoR/CCIP] --> Registry
    Platform -->|Mint on attestation| Registry[AssetRegistry ERC-721/1155]
    Investors -->|Stablecoin deposit| Vault[FundingVault ERC-4626]
    Vault --> Escrow
    Escrow -->|Deploy capital| SME
    Escrow -->|Repayment| Waterfall[DistributionWaterfall]
    Waterfall -->|Principal + yield| Vault
    Vault --> Token[ERC-3643 Security Token]
    Token --- Comp[ModularCompliance]
    Comp --- Identity[IdentityRegistry / ONCHAINID]
    Registry --> Vault
```
