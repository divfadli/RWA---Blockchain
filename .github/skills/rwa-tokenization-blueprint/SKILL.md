---
name: rwa-tokenization-blueprint
description: 'Design a practical onchain Real-World Asset (RWA) project on Ethereum, from use-case selection through to a working MVP roadmap. Use when: planning an RWA tokenization project; designing tokenized real estate, commodities, securities, private credit, trade finance, stablecoins, or supply-chain assets; choosing between ERC-3643, ERC-20, ERC-721/1155, and ERC-4626; architecting compliance, KYC/AML, whitelisting, or transfer restrictions; integrating Chainlink oracles, Proof of Reserve, or CCIP; writing an RWA pitch deck, technical specification, or whitepaper; scaffolding RWA smart contracts; or when the user says "tokenize an asset", "RWA project", "onchain asset", "permissioned token", or "real-world asset blueprint". Covers use-case fit analysis, token standard selection, contract architecture, legal/SPV wrap, regulatory compliance (MiCA, Reg D/S, eWpG), and a phased testnet-to-L2 MVP plan.'
argument-hint: 'Describe the real-world asset or RWA use case (e.g. "tokenized invoices", "fractional real estate")'
---

# RWA Tokenization Blueprint

Produce a structured, execution-ready blueprint for an onchain Real-World Asset project on the Ethereum ecosystem. The output must move past theory: every section resolves to a concrete decision (a standard, a contract, a legal wrap, a testable milestone).

## When to Use
- Designing a new RWA project or tokenization product.
- Choosing token standards and contract architecture for a real-world asset.
- Writing an RWA pitch deck, technical spec, or whitepaper section.
- Planning a demonstrable MVP on a testnet / L2.
- Reviewing an existing RWA design for compliance or architecture gaps.

## Core Principle

> **The token is a legal claim wrapped in code, not a synthetic promise.**
> If you cannot name (a) the legal entity that holds the asset, (b) the standard that enforces transfer rules, and (c) the milestone that proves it works — the design is not ready.

## Workflow

Follow these four stages in order. Each stage has a reference file with detail; load it when you reach that stage.

### Stage 1 — Select the Use Case
1. Pick **one** specific use case from the RWA list (see [use-cases.md](./references/use-cases.md)).
2. State the **real-world problem** in one paragraph: who suffers, what it costs, why it is slow or opaque.
3. State the **onchain advantage** — name at least two of: global liquidity, fractionalization, programmable settlement, transparency/auditability, compliance-by-construction, 24/7 markets.
4. Sanity-check **use-case fit** with the scoring rubric in [use-cases.md](./references/use-cases.md). Reject or defer if the asset fails the onchain-fit test.
5. Write a one-line pitch: *"X turns Y into Z."*

**Decision gate:** Asset has a clear legal owner, a measurable pain point, and at least two structural (not cosmetic) onchain advantages.

### Stage 2 — Design the Ethereum Architecture
1. Select **token standards** using the selection table in [architecture.md](./references/architecture.md). Typical RWA combination:
   - Compliant security token → **ERC-3643 (T-REX)**
   - Yield-bearing pool → **ERC-4626**
   - Unique asset → **ERC-721**; batched/homogeneous → **ERC-1155**
   - Settlement → **ERC-20** stablecoin (USDC/EURC)
   - Identity → **ERC-734/735 (ONCHAINID)**
2. Lay out **core contracts** (registry, vault, waterfall, escrow) with one responsibility each.
3. Add **compliance/restriction modules** (country restrict, accreditation, transfer lock, max holders/balance).
4. Specify **oracle integration** — Data Feeds (FX/pricing), Functions (offchain attestation), Automation (maturity trigger), Proof of Reserve, CCIP (cross-chain). See [architecture.md](./references/architecture.md).
5. Define the **money flow / distribution waterfall** as an ordered list.
6. Render an architecture diagram (Mermaid `flowchart`).

**Decision gate:** Every contract has one job, every oracle has a named trigger, and the waterfall has an explicit order.

### Stage 3 — Define Compliance, Legal & Verification
1. Explain how **offchain ownership is legally tied** to the onchain token — name the legal vehicle (bankruptcy-remote SPV, trust, or direct title) and the token's legal characterization (participation note, beneficial interest, security). See [compliance.md](./references/compliance.md).
2. Map the **regulatory framework**: KYC/AML, transfer restrictions, whitelisting, and the relevant regime (Reg D 506(c) / Reg S, MiCA, eWpG).
3. Define the **identity & verification flow** end-to-end (KYC → signed claim → ONCHAINID → IdentityRegistry check → revoke-on-fail).
4. List **AML monitoring** and **proof-of-reserve** controls.

**Decision gate:** You can name the exact contract that blocks a non-compliant transfer.

### Stage 4 — Build a Working MVP Roadmap
1. Define the MVP goal as one testable end-to-end flow.
2. Break into **phases** (0–6) with weeks and a **definition of done** per phase. See [mvp-roadmap.md](./references/mvp-roadmap.md).
3. Name the **network** per milestone (Sepolia → Base Sepolia → L2 mainnet).
4. Give each milestone a **demo** ("unauthorized wallet is blocked", "auto waterfall pays principal + yield").
5. List the **tooling stack** and the **audit** step before any mainnet pilot.

**Decision gate:** Every phase ends in something a stakeholder can *see working*, not a document.

## Output Format

Always emit the four numbered sections requested by the user (Use Case, Architecture, Compliance, MVP Roadmap). Use the fill-in template at [blueprint-template.md](./assets/blueprint-template.md) as the skeleton. Headings, bullet points, Mermaid for diagrams, tables for standard/regime selection. Professional tone suitable for a pitch deck or technical specification.

When the user asks to go further, scaffold the runnable MVP with the contract templates in [assets/contracts/](./assets/contracts/):
- [ReceivableRegistry.sol](./assets/contracts/ReceivableRegistry.sol) — ERC-721 per-invoice registry with oracle attestation gate.
- [FundingVault.sol](./assets/contracts/FundingVault.sol) — ERC-4626 stablecoin funding vault.
- [ComplianceModules.sol](./assets/contracts/ComplianceModules.sol) — country/accreditation/transfer-lock restriction modules.
- [ChainlinkAttestor.sol](./assets/contracts/ChainlinkAttestor.sol) — Chainlink Functions consumer for offchain invoice/repayment attestation.

## Quality Checklist
- [ ] One use case chosen, not a menu.
- [ ] Problem + at least two structural onchain advantages stated.
- [ ] Token standards named with a reason each.
- [ ] Every contract has a single responsibility.
- [ ] At least one oracle integration with a named trigger.
- [ ] Legal vehicle named and token legally characterized.
- [ ] The exact contract that blocks a non-compliant transfer is identified.
- [ ] MVP ends in a demonstrable end-to-end flow.
- [ ] Audit gate present before mainnet.
- [ ] One-line pitch included.

## Anti-Patterns
- **Standard soup**: listing ERC-20/721/1155/3646/4626 without saying which asset uses which.
- **Compliance as an afterthought**: "we will add KYC later" — restrictions must be in the token layer.
- **No legal vehicle**: tokenizing an asset with no enforceable offchain claim.
- **Roadmap of documents**: phases that produce specs, not working software.
- **Oracle hand-waving**: "we use Chainlink" with no named data source or trigger.
- **Vague pitch**: "revolutionary platform" instead of "X turns Y into Z".
