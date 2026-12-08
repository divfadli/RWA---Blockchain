# RWA Self-Review #3 — Receiva token conformance surface

**Produced by:** `rwa-compliance-review` skill (third pass, focused on the partial-freeze /
recovery / burn surface added in the ERC-3643 conformance work)
**Artifacts reviewed:** `src/token/ReceivaToken.sol`, `docs/ERC3643-CONFORMANCE.md`, tests

> Internal self-check, **not** a third-party audit.

## Findings (by severity)

| # | Severity | Checklist | Finding | At fault | Fix |
|---|----------|-----------|---------|----------|-----|
| 1 | **High** | A | `freezePartialTokens` **overwrites** `frozenTokens[wallet]` instead of accumulating. Calling it twice (`100` then `50`) leaves only `50` frozen — the second call *loosens* an existing freeze. ERC-3643 accumulates (`_frozenTokens += amount`). | `ReceivaToken.freezePartialTokens` | Accumulate with a balance bound |
| 2 | **High** | A | `burn` **blocks burning partially-frozen tokens** (`value <= transferableBalanceOf`) even though the code comment says an agent write-off may burn them. A defaulted/frozen position therefore cannot be written off. | `ReceivaToken._update` burn branch | Agent burn bypasses the freeze |
| 3 | **Medium** | A | `forcedTransfer` respects the partial freeze, while `recoveryAddress` (the same class of regulatory action) bypasses it. A regulator cannot seize partially-frozen funds via forced transfer. | `ReceivaToken.forcedTransfer` | Regulatory actions bypass freezes consistently |
| 4 | **High** | — | *(caught by the invariant suite while fixing #2)* Agent-burning frozen tokens reduced the balance **without** adjusting `frozenTokens`, leaving `frozenTokens > balance` — the ledger invariant broke. | `ReceivaToken._update` | Clamp `frozenTokens[from]` to `balanceOf(from)` after any burn |

## Passed

- **A (token layer):** identity gating, compliance on mint + transfer, `canTransfer`, ERC-165,
  agents, full freeze, recovery (verified replacement), reserve-gated issuance.
- **A (consistency):** `transferableBalanceOf` now returns 0 for a fully frozen wallet (review #2 fix).
- **C/D/E:** unchanged and correct.

## Summary

- **Critical: 0** · **High: 3 (fixed)** · **Medium: 1 (fixed)**
- **Fixed:** accumulation semantics; agent write-off can burn frozen tokens; regulatory
  actions (forced transfer, recovery) consistently bypass freezes while remaining identity- and
  compliance-checked; the freeze ledger is clamped after burns.
- **Ledger invariant preserved:** after any seize/burn, `frozenTokens[wallet] <= balanceOf(wallet)`
  (verified by the stateful invariant suite, 128,000 calls).
