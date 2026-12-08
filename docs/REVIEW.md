# RWA Self-Review — Receiva MVP

**Produced by:** `rwa-compliance-review` skill (self-audit)
**Artifacts reviewed:** `README.md`, `src/**`, `script/Deploy.s.sol`, `AGENTS.md`

> This is an internal pre-audit self-check, **not** a third-party audit. It does not
> make the code production-ready.

## Findings (by severity)

| # | Severity | Checklist | Finding | At fault | Fix |
|---|----------|-----------|---------|----------|-----|
| 1 | ~~High~~ **Fixed** | A | `MaxHoldersModule` / `MaxBalanceModule` named in the blueprint were not implemented | `src/ComplianceModules.sol` | Implemented both modules + tests; wired into deploy |
| 2 | ~~High~~ **Fixed** | A | Token ran compliance only on transfers, not on **mint**, so issuance was not capped | `src/token/ReceivaToken.sol` | Run `compliance.canTransfer` on mints too |
| 3 | ~~Medium~~ **Fixed** | D | PoR wired as a lending gate but nothing gated **token issuance** on reserves | `src/token/ReceivaToken.sol` | `mint` now requires `por.isFullyBacked(totalSupply + amount)` when a PoR is set |
| 4 | ~~Medium~~ **Fixed** | C | FIFO withdrawal queue could starve a later request under partial liquidity | `src/FundingVault.sol` | Queue now splits idle liquidity **pro-rata by remaining shares** (`processWithdrawQueue`) |
| 5 | ~~Low~~ **Fixed** | E | Deploy script required `IDENTITY_REGISTRY` with no demo path | `script/Deploy.s.sol` | `USE_MOCK_IDENTITY=true` deploys a `MockIdentityRegistry` (test only) |

## Passed

- **A (token layer):** `ReceivaToken._update` enforces identity (`contains`) on both sides + `compliance.canTransfer`; `freeze` and `forcedTransfer` exist; `forcedTransfer` still checks the recipient's identity. Revocation is instantaneous (identity/module state).
- **A (modules):** Country/sanctions, accreditation, and transfer-lock modules present with tests.
- **B (legal):** Blueprint names the SPV + participation-note characterization; README carries the not-audit-ready caveat.
- **C (ERC-4626):** `totalAssets()` includes deployed capital; `freeCapital` = idle balance; `deployCapital` gated on idle; waterfall identity balances (`gross = fee + principal + interest + residual`); settlement role is a separate authorized role; funded list deduped; FIFO queue avoids hard reverts.
- **D (oracles):** PoR is `AggregatorV3Interface`-shaped, has a staleness window, and is wired as a lending gate; oracle callbacks are access-controlled (DON forwarder); every oracle use names service + trigger.
- **E (hygiene):** `.env` gitignored; mocks marked test-only; deploy order correct; audit gate stated.

## Summary

- **Critical: 0** · **High: 2 (fixed)** · **Medium: 2 (fixed)** · **Low: 1 (fixed)**
- **All findings closed.** The withdrawal queue now distributes released liquidity pro-rata,
  so a large early request can no longer starve a later one.
- **Reminder:** this is an internal self-review, not a third-party audit. Mainnet requires an audit.
