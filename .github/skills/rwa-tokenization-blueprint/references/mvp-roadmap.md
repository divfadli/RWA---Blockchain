# Working MVP Roadmap

## MVP Goal
Define it as **one testable end-to-end flow**, e.g.:
> *KYC → stablecoin deposit → fund asset → accrue yield → auto-settle on maturity.*

## Network Ladder
Sepolia (dev) → Base Sepolia / Arbitrum Sepolia (integration) → L2 mainnet (pilot).

## Phases

### Phase 0 — Legal & Design (Weeks 1–3)
- Choose jurisdiction + legal vehicle; draft terms for the token's claim.
- Narrow to a single asset class, single currency, single jurisdiction.
- Define eligibility rules and compliance rule set.
- **Done:** signed-off design doc with named SPV and standards.

### Phase 1 — Project Scaffold (Weeks 2–4)
- Toolchain: Foundry or Hardhat, OpenZeppelin, T-REX (ERC-3643) suite, wagmi + viem + RainbowKit, The Graph, IPFS.
- Deploy empty contracts to Sepolia.
- **Demo:** contracts deploy and verify.

### Phase 2 — Identity & Compliance (Weeks 4–6)
- Deploy `IdentityRegistry`, `ClaimIssuers`, `TrustedIssuersRegistry`, `ClaimTopicsRegistry`.
- Integrate a mock KYC provider issuing ONCHAINID claims.
- Wire `ModularCompliance` (country + accreditation + transfer-lock).
- **Demo:** unauthorized wallet blocked; whitelisted wallet receives.

### Phase 3 — Funding Vault (Weeks 6–8)
- Deploy `FundingVault` (ERC-4626) with USDC; wrap shares in the ERC-3643 token.
- Test deposit/withdraw with KYC'd wallets.
- **Demo:** stablecoin in → compliant shares out.

### Phase 4 — Asset Onboarding (Weeks 8–10)
- Deploy `AssetRegistry` (ERC-721/1155) with oracle-attestation gate.
- Integrate Chainlink Functions (asset status/confirmation) + Data Feeds (FX/pricing).
- **Demo:** oracle-attested asset minted as a token with real metadata.

### Phase 5 — Settlement & Waterfall (Weeks 10–12)
- Deploy `DistributionWaterfall` + `Escrow`.
- Chainlink Automation triggers maturity settlement; simulate repayment and default.
- Push Proof-of-Reserve attestation onchain.
- **Demo:** full lifecycle — deploy capital, accrue yield, auto-settle.

### Phase 6 — Hardening & Pilot (Weeks 12–16)
- Audit (Trail of Bits / Quantstamp); fuzz + invariant tests.
- Deploy to production L2.
- Pilot with a real originator + a small set of eligible investors.
- **Demo:** real asset, real stablecoin, real yield on mainnet L2.

## Milestone Summary

| Milestone | Network | Definition of Done |
|-----------|---------|--------------------|
| M1 Compliance | Sepolia | Unauthorized transfers revert; KYC wallets pass |
| M2 Funding | Base Sepolia | Stablecoin in → compliant shares out |
| M3 Asset | Sepolia | Oracle-attested asset token minted |
| M4 Settlement | Base Sepolia | Auto waterfall pays principal + yield |
| M5 Audit | — | Clean audit + invariants pass |
| M6 Pilot | L2 Mainnet | Real asset, real stablecoin, real yield |

## Invariant (stateful fuzz) tests — the pre-audit bar

Before booking an audit, write invariant tests that must hold after ANY random sequence
of user actions. A handler contract with bounded random `deposit / deploy / repay /
requestWithdraw / process` functions, targeting the vault, then assert:

- **Escrow == queued shares**: vault's own share balance equals `totalQueuedShares`.
- **Queue bookkeeping**: sum of per-request `remaining` == tracked total queued.
- **Queued ≤ supply**: escrowed shares never exceed `totalSupply`.
- **Deployed ≤ fresh reserves**: the PoR gate cannot be bypassed by any call order.
- **Value conservation**: total stablecoin across all parties == total ever minted in
  (no value created or destroyed by the contract logic).

`forge test --match-contract *Invariant*` runs thousands of call sequences for free.
Catching an accounting bug here is orders of magnitude cheaper than in an audit.

## Rules
- Every phase ends in something a stakeholder can **see working** — never a document.
- **Audit is a gate**, not a phase after launch.
- Ship the compliance layer *before* the money layer, not after.
- **Invariants before audit** — if you can't state the vault's accounting invariants, you
  are not ready to book one.
