---
description: "Use when writing or reviewing Solidity for RWA / tokenized real-world assets: ERC-3643 permissioned securities, ERC-4626 funding vaults, asset registries (ERC-721/1155), ERC-20 stablecoin settlement, ONCHAINID identity, or Chainlink oracle integration. Enforces compliance-in-the-token-layer, one-job-per-contract, named oracle triggers, and the not-audit-ready caveat."
applyTo: "**/*.sol"
---

# Solidity — RWA Conventions

Applies to any Solidity in this workspace, including the blueprint templates under
`.github/skills/rwa-tokenization-blueprint/assets/contracts/`.

## Compliance
- **Transfer restrictions live in the token layer** via ERC-3643 `ModularCompliance` modules (country, accreditation, transfer-lock, max-holders/balance). Never implement compliance as an offchain/backend allowlist or a modifier on a bare ERC-20.
- Only wallets holding valid ONCHAINID (ERC-734/735) claims may hold or transfer a permissioned token. Default to reverting on an unverified counterparty.
- Provide a revocation path: expired KYC or a sanctions hit must block transfers immediately, with no manual cleanup.
- **Enforce compliance on mint, not only on transfer** — otherwise holder/balance caps are bypassable by issuing directly.
- **Views must agree with enforcement.** If `_update` blocks a fully frozen wallet, `transferableBalanceOf`/`canTransfer` must return 0/false too.

## Architecture
- **One job per contract.** Registry mints the asset, vault funds it, waterfall distributes, escrow holds. Do not build god-contracts.
- Keep the **distribution waterfall order explicit** and documented in code (fee → senior principal+interest → mezzanine/junior → residual).
- Use `Ownable`/role-gated admin functions for agent actions (`ISSUER`, `AGENT`, `TRANSFER_AGENT`, `PAUSER`).

## Standards
- Compliant security token → **ERC-3643**; yield pool → **ERC-4626**; unique asset → **ERC-721**; batched/homogeneous → **ERC-1155**; settlement → **ERC-20** stablecoin (USDC/EURC); identity → **ONCHAINID**.
- Never let a plain ERC-20 masquerade as a permissioned security token.

## Token conformance (ERC-3643 surface — lessons that fixed real bugs)
- **Partial freeze accumulates**: `frozenTokens[x] += amount`, never `= amount` (a second call must not loosen a freeze). Cap/bound by balance.
- **Keep the freeze ledger consistent**: after any burn or seizure, `frozenTokens[x] <= balanceOf(x)`.
- **Regulatory actions bypass freezes** (forced transfer, recovery) but still enforce identity; keep a single explicit bypass flag rather than scattering checks. Agent burns bypass the freeze so defaults can be written off.
- **Recovery clears freeze state before moving** the balance, and the replacement wallet must be verified.
- Advertise conformance via **ERC-165** `supportsInterface`.

## ERC-4626 funding vaults
- A vault that lends out assets **must override `totalAssets()` = idle + deployed**, or NAV collapses the moment capital is deployed.
- `freeCapital` = idle balance (not `totalAssets - deployed`, which double-counts); gate `deployCapital` on it.
- **Override `maxWithdraw`/`maxRedeem` to the idle amount.** The inherited views report the full balance-based claim while an immediate withdrawal beyond idle reverts — a view that overstates what works is an ERC-4626 conformance bug integrators will hit.
- Exclude any **first-loss reserve** from `totalAssets`/`freeCapital` (an earmark, not a share-holder asset); draw it down before losses hit senior NAV.
- The distribution layer is **not the vault owner** — give the vault an authorized `settlement`/`distributor` role.
- Redeem while capital is deployed must not hard-revert: use a **pro-rata** redemption queue (not strict FIFO, which starves later requests), and let redeemers **cancel** a pending request to recover un-filled shares.

## Oracles
- **Chainlink only**, and always name the service + trigger in a comment: Data Feeds (pricing/FX), Functions (offchain attestation), Automation (maturity/NAV), Proof of Reserve, CCIP (cross-chain).
- Never write "uses Chainlink" without a named trigger.
- **Staleness windows** on every feed; revert on stale/non-positive answers. Normalise feed decimals.
- Access-control every callback (DON forwarder / updater).
- Automation: `performUpkeep` must be **idempotent** and its predicate must exclude already-processed items.
- CCIP: gate to the router, whitelist **source chain + sender**, de-duplicate `messageId`, accept **only the settlement token**, and transfer the **declared amount** — never `balanceOf(address(this))`.

## Style & Safety
- Target a pinned `pragma solidity` (e.g. `^0.8.24`); prefer OpenZeppelin interfaces over reimplementing standards.
- Validate external inputs; `require` with a clear reason string or custom error.
- Use `uint64` for timestamps and `bytes32` for document/asset identifiers.

## Caveat — always surface this
- Treat **any RWA contract as NOT audit-ready** until an audit is recorded. Always surface this to the user and never present it as production code; a mainnet pilot requires a third-party audit first.
- The blueprint templates under `assets/contracts/` are explicitly MVP skeletons — the strongest form of this caveat.
