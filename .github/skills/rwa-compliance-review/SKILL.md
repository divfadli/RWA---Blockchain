---
name: rwa-compliance-review
description: 'Audit an existing RWA / tokenized-real-world-asset design or Solidity codebase for the compliance, legal, and financial-engineering gaps that cause real failures. Use when: reviewing an RWA project before a pilot; checking whether compliance lives in the token layer; auditing an ERC-4626 funding vault for NAV/accounting bugs; verifying a permissioned token (ERC-3643) enforces identity and transfer restrictions; checkpointing Proof-of-Reserve; checking that a legal vehicle backs the token; or when the user says "review this RWA design", "audit the contracts", "is this compliant", "find gaps", or "pre-audit checklist". Produces a prioritized findings list with severity and the exact contract/module at fault — it does NOT fix the code.'
argument-hint: 'Point at the design or repo to review (e.g. "review src/ and the blueprint")'
---

# RWA Compliance & Design Review

Audit an RWA design or codebase against the failure modes that actually sink tokenized-asset projects. Output a **prioritized findings list**, each with a severity, the exact contract/module at fault, and the fix — not a rewrite.

## When to Use
- Pre-audit / pre-pilot review of an RWA project.
- Reviewing an ERC-3643 token, ERC-4626 vault, or asset registry for correctness.
- Checking a design doc (blueprint) for missing legal/compliance pieces.
- When someone asks "is this ready?" or "what's missing?".

**Not for** designing a new project (use `rwa-tokenization-blueprint`) or writing code (use `rwa-contract-scaffold`).

## How to Review
1. Identify the artifacts: design doc, contracts under review, deploy script.
2. Run every checklist below. For each item, decide **PASS**, **FAIL**, or **N/A**, and cite the file/line.
3. Rank FAILs by severity: **Critical** (breaks the core guarantee), **High** (breaks under stress), **Medium** (weakens robustness), **Low** (hygiene).
4. Report in the Output Format below.

## Checklist A — Compliance in the Token Layer
- [ ] Transfer restrictions are enforced by the **token** (ERC-3643 `ModularCompliance` / `_update` hook), not by an offchain allowlist or a backend.
- [ ] Holding requires a valid **identity claim** (ONCHAINID `contains`) on **both** sides of a transfer.
- [ ] A **revocation path** exists: expired KYC or a sanctions hit blocks transfers with no manual cleanup.
- [ ] Modules present for the stated regime: country/sanctions, accreditation, transfer-lock, holder/balance caps.
- [ ] `freeze` and a regulated `forcedTransfer` path exist (and forced transfer still checks the recipient's identity).
- [ ] No bare ERC-20 masquerading as a permissioned security.
- [ ] Compliance runs on **mint** as well as transfer (otherwise caps are bypassable by issuing).
- [ ] **Views agree with enforcement**: `canTransfer` / `transferableBalanceOf` return the same answer `_update` enforces.

## Checklist A2 — Token freeze / recovery surface (ERC-3643)
- [ ] Partial freeze **accumulates** (`+= amount`), never replaces; bounded by balance.
- [ ] The freeze ledger stays consistent: after any burn/seizure, `frozenTokens[x] <= balanceOf(x)`.
- [ ] **Regulatory actions bypass freezes** (forced transfer, recovery) but still enforce identity; a single explicit bypass flag, not scattered checks.
- [ ] Agent **burn bypasses the freeze** so defaulted/frozen positions can be written off.
- [ ] Wallet **recovery** clears freeze state before moving the balance; the replacement must be verified.
- [ ] Conformance is advertised via **ERC-165** `supportsInterface`.
- [ ] Stateful invariants cover the freeze/recovery surface (frozen ≤ balance, fully-frozen ⇒ zero transferable).

## Checklist B — Legal Vehicle & Characterization
- [ ] A **legal vehicle** is named (SPV / trust / title holder); the token is not a naked synthetic.
- [ ] The token's **legal characterization** is stated (participation note / beneficial interest / security).
- [ ] Offchain-ownership linkage is described (assignment perfected, debtor notification hashed onchain).
- [ ] The regulatory regime is named (Reg D/S, MiCA, eWpG, …) and matches the module set.

## Checklist C — ERC-4626 Lending-Vault Correctness
- [ ] `totalAssets()` **includes deployed capital** (idle balance + totalDeployed). *(Critical — default collapses NAV when capital is lent out.)*
- [ ] `freeCapital` = idle balance (not `totalAssets - deployed`, which double-counts).
- [ ] `deployCapital` is gated on idle balance (cannot deploy funds that aren't there).
- [ ] `maxWithdraw`/`maxRedeem` are **overridden to the idle amount** — the inherited views
  overstate what an immediate withdrawal can achieve (which reverts), breaking ERC-4626 conformance.
- [ ] Fee base is explicit (off gross vs off yield) and the waterfall identity balances: `gross = fee + principal + interest + residual`.
- [ ] Separation of duties: the settlement/waterfall has an authorized role on the vault; it does **not** need to own it.
- [ ] Funded-asset list is deduped so repayment loops don't double-count.
- [ ] Redemptions while capital is deployed don't hard-revert: a queue exists and processes
  when liquidity frees up — and it is **pro-rata, not strict FIFO** (FIFO lets a large early
  request starve later ones).
- [ ] A redeemer can **cancel** a pending request and recover un-filled escrowed shares;
  the queue length is bounded to cap processing gas.
- [ ] Any **first-loss reserve** is excluded from `totalAssets`/`freeCapital` and drawn down
  before losses reach senior NAV.

## Checklist D — Proof-of-Reserve & Oracles
- [ ] PoR exists and is reachable as a Chainlink `AggregatorV3Interface`-shaped feed.
- [ ] PoR has a **staleness window** — old attestations count as unbacked.
- [ ] Lending/issuance is **gated on PoR** (`isFullyBacked(totalDeployed + amount)`), not just displayed.
- [ ] Every oracle use names the **service + trigger** (Feeds/Functions/Automation/PoR/CCIP) — no "we use Chainlink".
- [ ] Oracle callbacks are access-controlled (only the DON forwarder can fulfill).
- [ ] Data-Feed reads revert on **stale / non-positive** answers and normalise feed decimals.
- [ ] Automation `performUpkeep` is idempotent and its predicate excludes already-processed items.
- [ ] CCIP `ccipReceive` is router-gated, whitelists **source chain + sender**, de-duplicates
  `messageId`, accepts **only the settlement token**, and transfers the **declared amount**
  (never the receiver's full balance).

## Checklist E — Operational Hygiene
- [ ] `.env` is gitignored; no private keys or RPC secrets in code.
- [ ] Mocks are clearly marked test-only and excluded from production deploys.
- [ ] Deploy order is correct: identity → compliance → token → registry → vault → attestor → waterfall, then wiring.
- [ ] A first-party **audit gate** is recorded before any mainnet pilot.
- [ ] Every contract is surfaced as **NOT audit-ready** until that audit exists.

## Output Format

```
## RWA Review — <subject>
**Artifacts reviewed:** <files / doc>

### Findings (by severity)
| # | Severity | Checklist | Finding | At fault | Fix |
|---|----------|-----------|---------|----------|-----|
| 1 | Critical | C | totalAssets() omits deployed capital -> NAV collapse | FundingVault.totalAssets | override = idle + totalDeployed |
| ... |

### Passed
- <checklist id>: <what passed>

### Summary
<counts by severity> + the single most important thing to fix first.
```

## Rules
- **Cite the exact contract/function** for every FAIL — "the backend" is not an acceptable location for a restriction.
- **Do not fix the code** — report only. (Defer fixes to `rwa-contract-scaffold` or a follow-up task.)
- A Critical finding about NAV or over-issuance outranks any number of Low hygiene nits.
- If a design doc is the only artifact, still run every checklist item and mark unverifiable ones **FAIL (unverifiable)**, not PASS.
