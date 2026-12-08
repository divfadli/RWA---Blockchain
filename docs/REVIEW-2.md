# RWA Self-Review #2 — Receiva MVP (expanded surface)

**Produced by:** `rwa-compliance-review` skill (second pass, after adding MaturityKeeper,
PriceOracle, and CCIPRepaymentReceiver)
**Artifacts reviewed:** `README.md`, `src/**`, `script/Deploy.s.sol`, `docs/AUDIT.md`

> Internal self-check, **not** a third-party audit.

## Findings (by severity)

| # | Severity | Checklist | Finding | At fault | Fix |
|---|----------|-----------|---------|----------|-----|
| 1 | **High** | D | `ccipReceive` sweeps the receiver's **entire** balance of any token named in `destTokenAmounts`, not the declared `amount`, and never checks the token is the settlement asset. A whitelisted sender (or any token the receiver happens to hold) could be over-transferred, and the `bridged == gross` check is measured on swept balances rather than declared amounts. | `src/CCIPRepaymentReceiver.sol` | Transfer exactly `destTokenAmounts[i].amount`; require the token == the settlement token |
| 2 | Medium | E | `MaturityKeeper.performUpkeep` is permissionless; a caller can pass an **arbitrary** `performData` window. It cannot cause loss (markMatured is guarded + idempotent), but it lets anyone drive gas-bounded scans out of band. | `src/MaturityKeeper.sol` | Acceptable per the Chainlink Automation pattern; document + consider validating the caller is the Automation forwarder |

## Passed

- **A (token layer):** unchanged and correct — identity + compliance on mint and transfer, freeze, forced transfer, caps.
- **C (ERC-4626):** NAV, reserve gate, pro-rata queue, default write-off all still correct; invariants hold.
- **D (oracles):** PoR/Data Feeds/Automation all name service + trigger, have staleness windows, and are access-controlled. CCIP has router gating, sender+chain whitelisting, and a replay guard.
- **E (hygiene):** `.env` gitignored; mocks test-only; deploy order correct; audit gate documented.

## Summary

- **Critical: 0** · **High: 1 (fixed)** · **Medium: 1 (documented)** · **Low: 0**
- **Fixed:** CCIP token handling now transfers the declared amount per token and validates
  the token is the settlement asset.
- **Accepted:** permissionless `performUpkeep` is the standard Chainlink Automation posture.
