# Compliance, Legal & Verification Layer

## Tying Offchain Ownership to Onchain Tokens

1. **Name the legal vehicle.** The asset is assigned to / held by a bankruptcy-remote entity (SPV, trust, or foundation). Examples: Cayman/BVI SPV, Delaware LLC, Luxembourg securitization vehicle.
2. **Characterize the token legally.** The token represents a *participation interest / beneficial claim / security* against that vehicle — never a naked synthetic. Write this into the terms.
3. **Perfect the assignment.** Legal opinion confirms the vehicle is the true creditor/owner and token holders' rights are enforceable in the chosen jurisdiction.
4. **Record consent.** Debtor notification/acknowledgment (where required) is captured and hashed onchain via oracle attestation.
5. **Reconcile continuously.** Proof-of-Reserve attestation ties outstanding tokens to verified offchain assets.

## Regulatory Framework Map

| Area | Mechanism / Regime |
|------|--------------------|
| Investor eligibility | ERC-3643 `IdentityRegistry`; claim-based (ONCHAINID) |
| KYC/AML | Offchain provider (Sumsub/Onfido/etc.) → signed claims → bound to wallet |
| Transfer restrictions | `ModularCompliance`: country, accreditation, lockup, holder-cap modules |
| US securities | Reg D 506(c) / Reg S; token = restricted security; transfer agent + Form D |
| EU securities | MiCA (stablecoins), eWpG (Germany), national prospectus regimes |
| Stablecoin settlement | USDC/EURC; monitor MiCA EMT/ART rules for any in-house token |
| AML monitoring | Onchain analytics (Chainalysis/TRM) + wallet screening on deposit/withdraw |
| Proof of Reserve | Auditor-attested, published on schedule, pushed onchain |

## Identity & Verification Flow

1. Investor/originator completes KYC with the provider.
2. Provider (or authorized ClaimIssuer) signs a **claim** (`kyc=valid`, `country=SG`, `accredited=true`).
3. Claim is written to the user's **ONCHAINID** contract.
4. `IdentityRegistry` verifies the claim on every mint/transfer; transaction reverts if invalid.
5. Revocation (sanctions hit, expired KYC) instantly blocks transfers — no manual cleanup.

## The Non-Negotiable Test

> **Can you name the exact contract + module that blocks a non-compliant transfer?**
> If the answer is "our backend checks it" — the design fails. Restrictions must live in the token layer (`ModularCompliance` via the ERC-3643 token), not in an offchain allowlist.

## Two Enforcement Points (not one)

Compliance must gate **both** entry points — a check on transfers alone is a common hole:

- **Transfer / forcedTransfer** — identity on both sides + all modules.
- **Mint (issuance)** — must also run the modules, or holder/concentration caps and any
  reserve limit are bypassable by issuing directly to holders.

Likewise, cap **issuance** and **lending** against Proof-of-Reserve, not just display reserves:
`mint` requires `por.isFullyBacked(totalSupply + amount)` and the vault's `deployCapital`
requires `por.isFullyBacked(totalDeployed + amount)`.

## Common Legal/Compliance Gaps

- No legal vehicle named → token has no enforceable backing.
- KYC treated as a one-time gate → no revocation path for sanctions/expiry.
- Transfer restrictions enforced centrally → censorable and non-portable.
- Proof-of-Reserve is a PDF, not an onchain attestation → unverifiable by token holders.
