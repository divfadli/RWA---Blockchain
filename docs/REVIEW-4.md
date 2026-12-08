# RWA Self-Review #4 — T-REX migration & adapter surface

**Produced by:** `rwa-compliance-review` skill (fourth pass, focused on the T-REX
migration path and `TREXIdentityAdapter`)
**Artifacts reviewed:** `src/TREXIdentityAdapter.sol`, `src/mocks/MockTREXRegistry.sol`,
`test/TREXMigration.t.sol`, `docs/ERC3643-CONFORMANCE.md`

> Internal self-check, **not** a third-party audit.

## Findings

| # | Severity | Checklist | Finding | At fault | Fix |
|---|----------|-----------|---------|----------|-----|
| 1 | **High** | A | **Silent stale-registry trap.** Migrating means calling `token.setIdentityRegistry(adapter)` — but the compliance modules (`CountryRestrict`, `Accreditation`) hold their **own immutable** registry reference from construction. They keep reading the **old** registry and fail **silently** (no revert), so eligibility is silently wrong after migration. | `ComplianceModules` + migration procedure | Migration must re-deploy the modules against the adapter; documented + asserted in tests |
| 2 | Medium | A | Operator-maintained `sanctioned` / `accredited` flags are **not cleared** when a T-REX identity is deleted, so a re-registered wallet at the same address inherits stale accreditation. | `TREXIdentityAdapter` | Clear operator flags on revoke (operator action); documented as a trust point |
| 3 | Medium | B | The adapter introduces **two trusted operator mappings** (sanctions, accreditation) with no onchain provenance. A malicious/compromised owner can mark any wallet accredited. | `TREXIdentityAdapter` | Replace with ONCHAINID claim checks in production; treated as a hot key |
| 4 | Low | E | `ReceivaToken.setIdentityRegistry` allows the owner to swap in a permissive registry at any time (existing centralization, now more reachable). | `ReceivaToken` | Transfer ownership to a timelock/multisig before mainnet |

## Passed

- **A:** identity still gates mint + transfer after migration; revocation through T-REX
  blocks immediately (test `test_revokedTREXIdentityBlocksAtOnce`).
- **A:** accreditation and sanctions still enforced through the adapter.
- **A:** the adapter is a pure read bridge — it custodies nothing and moves no funds.
- **C/D:** no change; vault/oracle invariants unaffected.
- **E:** operator flag setters are `onlyOwner`.

## Summary

- **Critical: 0** · **High: 1 (mitigated)** · **Medium: 2 (documented)** · **Low: 1 (documented)**
- **The trap to remember:** *a migration that only re-points the token is incomplete.*
  Modules, not the token, are where country/accreditation checks actually run.

## Evidence

`test/TREXMigration.t.sol` executes the migration and asserts each property above,
including the stale-registry behaviour when modules are not re-pointed.
