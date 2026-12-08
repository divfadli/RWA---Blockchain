# Audit Handoff — Receiva MVP

> **Purpose:** scope a third-party audit of the Receiva RWA MVP. This document is the
> handoff package; it does **not** constitute an audit. Do not deploy to mainnet until a
> qualified auditor has reviewed the code and remediated findings.

## 1. Scope (in)

| Contract | Path | Responsibility |
|---|---|---|
| `ReceivaToken` | `src/token/ReceivaToken.sol` | ERC-3643-style permissioned token: identity + compliance on mint/transfer, agents, full + **partial freeze** (accumulating), **recovery**, forced transfer (regulatory bypass), ERC-165, optional reserve-gated issuance |
| `ModularCompliance` | `src/ModularCompliance.sol` | Runs registered restriction modules; `canTransfer` + hooks |
| `ComplianceModules` | `src/ComplianceModules.sol` | Country, accreditation, transfer-lock, max-holders, max-balance |
| `FundingVault` | `src/FundingVault.sol` | ERC-4626 vault: NAV accounting, reserve-gated lending, **pro-rata cancellable** redemption queue, **first-loss buffer**, default write-off, `maxWithdraw`/`maxRedeem` overridden to idle |
| `DistributionWaterfall` | `src/DistributionWaterfall.sol` | Ordered repayment split (fee → principal+interest → residual) |
| `ReceivableRegistry` | `src/ReceivableRegistry.sol` | ERC-721 asset registry, gated by oracle attestation, maturity lifecycle |
| `MaturityKeeper` | `src/MaturityKeeper.sol` | Chainlink Automation trigger: flags assets past maturity |
| `ProofOfReserve` | `src/ProofOfReserve.sol` | Attested reserves feed, staleness window, backing checks |
| `PriceOracle` | `src/PriceOracle.sol` | Chainlink Data Feeds FX/price conversion, decimals + staleness |
| `CCIPRepaymentReceiver` | `src/CCIPRepaymentReceiver.sol` | Chainlink CCIP: cross-chain repayments, router/sender gating, replay guard, **settlement-token-only**, transfers the **declared amount** |
| `ChainlinkAttestor` | `src/ChainlinkAttestor.sol` | Chainlink Functions consumer (`FunctionsClient`): encodes a request, sends via the router, stores the attestation; `_fulfillRequest` is router-gated |
| `TREXIdentityAdapter` | `src/TREXIdentityAdapter.sol` | T-REX bridge: `contains`/`countryOf` pass-through, **ONCHAINID-claim** accreditation with a default-off operator fallback |

Deploy orchestration: `script/Deploy.s.sol`.

## 2. Scope (out)

- `src/mocks/*` — test doubles, never deployed to production.
- The real T-REX / ONCHAINID suite (this MVP uses a subset; production swaps in the
  Tokeny implementation).
- Offchain components: KYC provider, ERP/bank data feeds, Chainlink DON JS source.
- Legal/regulatory review (separate, non-technical workstream).

## 3. Priority focus areas

1. **ERC-4626 accounting.** Verify `totalAssets()` (idle + deployed) can never be
   manipulated; check share price around deploy/repay/default boundaries and the
   rounding in `previewRedeem`/`convertToShares`.
2. **Pro-rata redemption queue.** Confirm the `remaining` bookkeeping, head advancement,
   and integer-division rounding cannot leak value or strand shares. Look for a request
   that is skipped but never drained.
3. **Compliance bypass.** Attempt to move or mint tokens without passing
   `IdentityRegistry` + every `ModularCompliance` module (including `forcedTransfer`,
   `burn` paths, and 0-value / self-transfer edge cases).
4. **Reserve-gate bypass.** Attempt to mint or deploy capital beyond fresh attested
   reserves (stale window, rounding, direct calls).
4b. **CCIP message handling.** Attempt to deliver from a non-router, an untrusted
   chain/sender, a replayed `messageId`, a non-settlement token, or a message whose
   declared amount exceeds what was delivered. Confirm only the declared amount moves.
4c. **Freeze / recovery surface.** Attempt to move frozen (full or partial) tokens, or to
   leave `frozenTokens[x] > balanceOf(x)` after a burn/seizure. Confirm regulatory actions
   (`forcedTransfer`, `recoveryAddress`) bypass the freeze but **not** the identity check,
   and that partially-frozen balances cannot be spent.
4d. **Redemption-queue lifecycle.** Confirm cancellation recovers exactly the un-filled
   shares, a cancelled request is never paid, the head cannot be stranded, and the queue
   cap cannot be bypassed to grief processing gas.
5. **Access control.** Verify agent/owner/settlement/distributor/updater roles cannot be
   escalated; confirm no function is missing a modifier.
6. **Oracle callback.** Verify `ChainlinkAttestor.fulfillRequest`, `ChainlinkAttestor`
   requests, and `ProofOfReserve.updateReserves` can only be driven by the authorized
   forwarder/updater.
7. **Lint suppressions.** The tree is lint-clean under `forge lint --deny warnings`. Every
   `forge-lint: disable-*` directive is justified in a comment; please review each one and
   confirm the stated reason holds. Two findings were fixed in code instead of suppressed
   (see `README.md` → *Static analysis*):
   - `MaturityKeeper.performUpkeep` now enforces `count <= batchSize`; before, a caller
     could pass an unbounded `performData`.
   - `MaturityKeeper` emits `Matured` before `markMatured`.
   Also confirm that `ReceivableRegistry.setKeeper` and
   `DistributionWaterfall.setDistributor` rejecting `address(0)` does not break an
   intended operational flow (previously zero silently disabled the role).
8. **Deploy configuration guard.** `Deploy.requireProductionConfig` refuses a
   non-local deploy without `CHAINLINK_FUNCTIONS_ROUTER` and `CHAINLINK_DON_ID`, because an
   unset router makes the **deployer** the attestation authority. Reviewers should confirm
   (a) the guard keys off `block.chainid` in a way that cannot be spoofed by the target
   chain, and (b) no deployment path (script, workflow, direct `deploy()` call) can install
   the deployer as the router on a live network. Local chains 31337/1337 are exempt by design.

## 4. Known limitations (already documented, not bugs)

- **First-loss buffer is opt-in and single-tier** — `firstLossReserve` absorbs a default before
  it reaches senior NAV, but it must be funded explicitly and provides no mezzanine/junior
  tranche. Confirm the funding/drawdown paths are sound.
- **Withdrawal liquidity** — redemptions beyond idle capital queue; they are paid pro-rata
  as repayments free liquidity. There is no hard guarantee of immediate exit.
- **`MockIdentityRegistry`** is a stand-in for the T-REX registry.
- **`ERC-3643` subset** — partitioning and granular agent roles are not implemented.
  See `docs/ERC3643-CONFORMANCE.md` for the full implemented-vs-deferred matrix and the
  T-REX migration path.
- **Identity registry trust** — the token trusts `IIdentityRegistry.contains`/`countryOf`/
  `isAccredited`. Eligibility is only as sound as that registry; production must use a real
  ONCHAINID-backed registry, not the mock.
- **Operator accreditation fallback is opt-in** — `TREXIdentityAdapter` resolves accreditation
  from ONCHAINID claims; the operator flag is **off by default**, reverts while disabled, and
  is reported per wallet by `accreditationSourceOf`. Confirm a deployment cannot leave it on
  by accident before a mainnet pilot.
- **Admin keys are single-signer until handed over** — every contract is `Ownable2Step`, but
  the deployer is the owner until `script/TransferOwnership.s.sol` runs and the
  timelock/multisig calls `acceptOwnership()`. Confirm that handover is complete before mainnet.
- **The attestation source function is offchain** — `ChainlinkAttestor` enforces who may
  deliver (`msg.sender == router`) but not what the DON's JavaScript checks. The attestation's
  correctness is only as good as the Functions source and the subscription controlling it.
  Also note: `requestAttestation` is `onlyOwner`, so onboarding an asset needs an owner
  transaction plus subscription credit.
- **Admin keys are single-signer until handed over** — every contract is `Ownable2Step`, but
  the deployer is the owner until `script/TransferOwnership.s.sol` runs and the timelock/multisig
  calls `acceptOwnership()`. Confirm that handover is complete before mainnet.

## 5. Test evidence

| Suite | Tests | Command |
|---|---|---|
| Unit + integration | 156 across 16 suites | `forge test --no-match-contract "VaultInvariantTest\|TokenInvariantTest"` |
| Vault stateful invariants | 1 run (8 invariants, 256 runs) | `forge test --match-contract VaultInvariantTest` |
| Token stateful invariants | 1 run (4 invariants, 256 runs) | `forge test --match-contract TokenInvariantTest` |
| Waterfall property fuzz | 3 (256 runs each) | `forge test --match-contract WaterfallFuzzTest` |
| Sepolia fork | 2 (skip w/o RPC) | `forge test --match-contract SepoliaForkTest --fork-url $SEPOLIA_RPC_URL` |

Per-suite breakdown of the 156: `ReceivaTokenTest` 26, `TREXMigrationTest` 16,
`DeploySmokeTest` 15, `ChainlinkAttestorTest` 13, `PriceOracleTest` 11,
`ComplianceModuleTest` 10, `CCIPRepaymentReceiverTest` 9, `FirstLossTest` 8,
`MaturityKeeperTest` 8, `ProofOfReserveTest` 8, `LifecycleTest` 7, `VaultViewsTest` 6,
`WithdrawCancelTest` 6, `GovernanceTest` 5, `VaultReserveTest` 5, `WaterfallFuzzTest` 3.
(`SepoliaForkTest` adds 2 skipped without an RPC.)

Verified against forge 1.8.5 / solc 0.8.24 on the commit recorded in §7.

**Reproduction status at scope freeze.** Two different baselines exist, deliberately:

| Baseline | Unit + integration | Notes |
|---|---|---|
| Tag `v0.1.0-audit-scope` | 127 passed / 2 skipped | the frozen scope; re-verified from a fresh clone |
| `master` after P1/P2 remediation | 151 passed / 2 skipped | router-based attestor, ONCHAINID accreditation, two-step ownership |
| `master` after P3 deploy hardening | 156 passed / 2 skipped | adds the live-chain deploy guard |

The frozen tag was re-verified from a clean clone
(`git clone --recurse-submodules`, then `forge build` + `forge test`), which reproduced
127 passed / 0 failed / 2 skipped.

GitHub Actions did **not** run at scope freeze: every job was blocked before startup by an
account billing lock (`The job was not started because your account is locked due to a
billing issue.`). That is an account-level block, not a test or workflow defect. An auditor
should therefore rely on the clean-clone reproduction, and CI should be confirmed green
once the account lock is cleared.

Vault invariants: escrow == queued shares; queue bookkeeping; queued ≤ supply; deployed ≤ fresh
reserves; USDC conservation; freeCapital ≤ totalAssets; first-loss reserve ≤ balance;
`maxWithdraw` ≤ idle for every holder.

Token invariants: frozen ≤ balance; transferable ≤ balance; a fully frozen wallet has zero
transferable; `canTransfer` agrees with the freeze state exactly.

Waterfall property fuzz: the split is exactly conserved (fee + principal + yield + residual ==
gross, no dust left in the contract, each party paid exactly its share); the system can never
pay out more than it received; a gross below fee + owed reverts.

## 6. Questions for the auditor

- Is `totalAssets()` safe under a default *during* an active queue drain?
- Can integer rounding in the pro-rata split create a dust request that never drains?
- Is the `onlyOwnerOrSettlement` split sufficient, or should settlement be time-bounded?
- ERC-3643 conformance: which gaps (ONCHAINID claims, partition) are mandatory for the target regime?
  See `docs/ERC3643-CONFORMANCE.md`.
- Does the PoR staleness window need to block *repayments* as well as issuance/lending?
- Does `recoveryAddress` need an onchain proof (ONCHAINID) that the agent acted for the holder?
- Can a cancel-then-reprocess ordering strand or double-count shares in the redemption queue?
- Should `maxQueueLength` be enforced against a flat cap or a value-weighted one?

## 7. Engagement

- **Repo:** <https://github.com/divfadli/RWA---Blockchain.git>
- **Audit-scope tag:** `v0.1.0-audit-scope` — the tag identifies the exact tree under
  audit. Resolve it with `git rev-parse v0.1.0-audit-scope^{tree}`; do not rely on a
  hash written inside this file, since writing it here would change it.
- **Code baseline commit:** `15169a547830ac68aeea12ec73d52b394d0b26cc` — the tag adds
  only this document's pin on top, so `git diff 15169a547830ac68aeea12ec73d52b394d0b26cc
  v0.1.0-audit-scope --stat` must show `docs/AUDIT.md` and nothing else.
- **Toolchain pinned:** forge 1.8.5, solc 0.8.24, `via_ir = true`, optimizer 200 runs.
- **Dependencies pinned as submodules** (see `.gitmodules` + `foundry.lock`):
  `forge-std v1.17.0`, `openzeppelin-contracts v5.7.0`, `chainlink-evm v0.3.3`.
  Reproduce with `git clone --recurse-submodules` then `forge build && forge test`.
- **Candidate auditors:** Trail of Bits, OpenZeppelin, Quantstamp, Spearbit.
- **Remediation gate:** findings fixed + invariants re-run before any mainnet deployment,
  then re-tag (`v0.1.x-audit-remediated`) and diff against the audit tag.
