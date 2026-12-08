# ERC-3643 Conformance — Receiva MVP

`ReceivaToken` is an **MVP subset** of ERC-3643 (T-REX). This documents exactly what is
implemented, what is deliberately deferred, and where a production deployment should use
the [Tokeny T-REX suite](https://github.com/TokenySolutions/T-REX) instead.

> **Not audit-ready.** This is a conformance note, not a certification.

## Implemented

| ERC-3643 requirement | Status | Where |
|---|---|---|
| Identity-gated transfers (`contains`) on both sides | ✅ | `ReceivaToken._update` |
| Pluggable compliance on every transfer/mint/burn | ✅ | `ModularCompliance` + `canTransfer` hook |
| `canTransfer(from,to,amount)` view | ✅ | `ReceivaToken.canTransfer` |
| Agent role (mint / burn / freeze / forced transfer) | ✅ | `onlyAgent` |
| Full wallet freeze | ✅ | `freeze(wallet, bool)` |
| Partial token freeze (accumulating) | ✅ | `freezePartialTokens` / `unfreezePartialTokens` |
| Wallet recovery | ✅ | `recoveryAddress` |
| Forced transfer (court order) | ✅ | `forcedTransfer` (bypasses freezes **and** compliance hooks, keeps the identity check) |
| Agent write-off of frozen tokens | ✅ | `burn` (agent path bypasses the freeze) |
| ERC-165 interface detection | ✅ | `supportsInterface` |
| Mint/burn gated + compliance-enforced | ✅ | `mint` / `burn` |
| Optional issuance cap vs. reserves | ✅ (extension) | `reserveOracle` |

## Deferred (use the T-REX suite for production)

| Requirement | Why deferred | Impact if missing |
|---|---|---|
| **ONCHAINID** (ERC-734/735) claim contracts | The MVP reads accreditation claims through `TREXIdentityAdapter` when configured; it does not ship an identity/claim deployment | Production needs the T-REX identity suite |
| **Claim issuers / trusted issuers registry** | A single trusted claim (issuer + topic) is configurable; rotating a set of issuers is not modelled | Cannot express issuer sets or multi-topic KYC policies |
| **Trusted-issuer topic registry** | One topic is configurable per adapter (`setAccreditationClaim`) | A topic change is an owner call, not a registry rotation |
| **Recovery via ONCHAINID** | `recoveryAddress` takes the id as a parameter | No onchain proof the agent acted for the holder |
| **ERC-3643 canonical interface id** | Local id `0x9d2f9d0b` | Integrators must not assume T-REX's id |
| **Partition / partial-fungibility** | Not modelled | Cannot split a security into classes |
| **Granular agent roles** (ISSUER / TRANSFER_AGENT / PAUSER) | Single `agent` flag | Coarse authority separation |
| **`batchForcedTransfer` / batch ops** | Single-item only | Higher gas for bulk regulatory actions |

## Migration path to full T-REX

**Executed and verified** by `TREXIdentityAdapter` + `test/TREXMigration.t.sol`.

1. Deploy the T-REX `IdentityRegistry`, `ClaimIssuersRegistry`, `ClaimTopicsRegistry`,
   `TrustedIssuersRegistry`, and `ModularCompliance` from the Tokeny suite.
2. Deploy `TREXIdentityAdapter(owner, trexIdentityRegistry)` — it maps `contains` and
   `countryOf` onto T-REX and answers `isAccredited` from the investor's ONCHAINID claim.
3. `ReceivaToken.setIdentityRegistry(address(adapter))`.
4. **Re-deploy every compliance module against the adapter** and re-register them on
   `ModularCompliance`. Modules store the registry **immutably**, so skipping this leaves
   them checking the *old* registry — and they fail **silently** (no revert).
5. Replace the local interface id with the T-REX one and re-publish `supportsInterface`.
6. Move to `Token` (T-REX) for the full surface (recovery, partition, agent roles), keeping
   the surrounding MVP contracts (`FundingVault`, `DistributionWaterfall`, `ReceivableRegistry`,
   oracles) unchanged.

> ⚠️ **The migration trap (step 4).** Re-pointing only the token is an *incomplete*
> migration: country and accreditation are enforced by the **modules**, which keep their
> own immutable registry reference. There is no revert — eligibility is just silently
> evaluated against stale data. `test_staleModulesAreTheMigrationTrap` reproduces it.

### Running it against a live deployment

`script/MigrateToTREX.s.sol` performs all four steps in one broadcast:

```bash
PRIVATE_KEY=$OWNER_KEY \
TREX_REGISTRY=$TREX \
TOKEN_ADDRESS=$TOKEN \
COMPLIANCE_ADDRESS=$COMPLIANCE \
OLD_MODULES=0xaaa,0xbbb,0xccc,0xddd,0xeee \
forge script script/MigrateToTREX.s.sol --rpc-url $SEPOLIA_RPC_URL --broadcast -vv
```

- **Preflight** refuses to run unless the caller owns both the token and compliance.
- **Idempotence guard** refuses if the token already points at the target registry.
- New modules are registered **before** old ones are retired, so there is never a window
  with no restrictions.
- `OLD_MODULES` is **explicit** (comma-separated), not inferred — removing the wrong
  module would silently drop a live restriction.
- Post-migration: `modulesLength()` should be **5**. Anything higher means stale modules
  are still active.

Verified end-to-end on a local node: after migration the token pointed at the adapter and
`modulesLength()` returned 5 (down from 10 mid-migration).

A GitHub workflow (`.github/workflows/migrate-trex.yml`) runs the same script with an
ownership preflight, a dry run, and a post-migration invariant check.

### Adapter trust model

**Accreditation is ONCHAINID-first.** `isAccredited(wallet)` reads the investor's ONCHAINID
claim store through the trusted claim configured with
`setAccreditationClaim(issuer, topic)`. A non-zero signature plus `data == 1` is the
accredited marker, so revocation is immediate and needs no operator action.

The operator fallback is a trust point and is deliberately explicit:

- it is **off by default** (`operatorAccreditationEnabled == false`);
- `setOperatorAccredited` **reverts** while it is off, so provenance cannot be bypassed quietly;
- `accreditationSourceOf(wallet)` reports `1` (ONCHAINID) or `2` (operator) per wallet, so an
  auditor can see exactly where each eligibility decision came from.

`sanctioned` remains operator-maintained because sanctions are an AML/offchain concern with
no ONCHAINID equivalent. Call `clearOperatorFlags(wallet)` when a T-REX identity is deleted so
a re-registered address cannot inherit stale accreditation.

## Oracle + governance surface (added after review #4)

- **`ChainlinkAttestor` is now a real `FunctionsClient`**: it encodes an inline-JS request and
  sends it through the Functions router. `fulfillRequest` is reachable **only** through
  `handleOracleFulfillment`, which enforces `msg.sender == router` — the router, not a
  hand-managed forwarder address, is the fulfillment authority.
- **Every admin contract is `Ownable2Step`**: `transferOwnership` only starts the handover and
  the new owner must call `acceptOwnership()`, so a mistyped destination leaves the old owner
  in control instead of bricking the system. `script/TransferOwnership.s.sol` drives the
  handover to a timelock/multisig.

## Test evidence

`test/ReceivaToken.t.sol` — 26 tests covering identity gating, compliance modules (country /
accreditation / lockup / caps), the reserve gate, **partial freeze** (accumulating), **unfreeze**,
**recovery**, **forced transfer** (seizes frozen funds), agent **write-off** of frozen tokens, and
**ERC-165 detection**.

`test/TokenInvariants.t.sol` — stateful fuzz (128,000 calls) asserting, after any sequence of
mint / burn / freeze / unfreeze / transfer / forced-transfer / recovery:

- partially frozen amount never exceeds the balance;
- transferable balance never exceeds the raw balance;
- a **fully frozen wallet has zero transferable balance**;
- `canTransfer` agrees with the freeze state exactly (n → true, n+1 → false).

The last two caught a real bug: `transferableBalanceOf` did not return 0 for a fully frozen
wallet (the transfer path blocked via `frozen[from]`, but the view disagreed). Fixed so views
and enforcement agree — the property integrators depend on.

## Interfaces implemented

- `IERC20` (+ EIP-2612 is **not** implemented — transfer restrictions make gasless approvals
  less useful; add deliberately if needed).
- `IERC165` and a local ERC-3643 token id.
- `IIdentityRegistry` (MVP) — a superset is provided by T-REX.
