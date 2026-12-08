# RWA Use Cases — Selection & Fit

## The RWA Use-Case List

| # | Use Case | Typical Asset | Natural Onchain Win |
|---|----------|---------------|---------------------|
| 1 | Tokenization of real-world assets | Mixed portfolio | Fractionalization, liquidity |
| 2 | Real estate & property | Title, rent streams | Fractional ownership, 24/7 transfer |
| 3 | Commodities | Gold, oil, carbon | Atomic settlement, PoR |
| 4 | Securities & financial assets | Bonds, funds, equity | T+0 settlement, automated coupon |
| 5 | Credit & lending | Loans, receivables | Programmable waterfall, transparency |
| 6 | Supply chain & trade finance | Invoices, bills of lading | Global funding, instant settlement |
| 7 | Payments & stablecoins | USD/EUR e-money | Programmable money, cross-border |
| 8 | Ownership & asset management | Funds, SPVs | Auto accounting, composability |
| 9 | Identity, compliance & verification | KYC/AML claims | Reusable credentials, revocation |
| 10 | Onchain infrastructure for traditional assets | Custody, rails | Interoperability, audit trail |
| 11 | Other real-world value bridges | Energy, compute, IP | New market access |

## Onchain-Fit Rubric (score 1–5 each)

Score the candidate asset before committing. **Total ≤ 12 → deprioritize or reframe.**

1. **Verifiability** — Can ownership/state be attested by a trusted offchain source?
2. **Standardizability** — Does it fit an existing standard (ERC-3643/721/1155/4626) without custom hacks?
3. **Liquidity demand** — Are there real buyers who would trade or fund it onchain that cannot today?
4. **Settlement benefit** — Does onchain settlement materially cut time/cost vs. the status quo?
5. **Legal enforceability** — Can a legal vehicle hold the asset and grant token holders enforceable rights?
6. **Compliance tractability** — Can eligibility rules be expressed as onchain claims + modules?
7. **Data/oracle availability** — Is there a reliable price/status/attestation source (Chainlink-able)?
8. **Fractionalization upside** — Does splitting the asset unlock a larger investor base?

## Fit Heuristics by Category

- **Strong fit (build first):** private credit / receivables, tokenized T-bills & money-market funds, gold, stablecoins, real-estate rent streams, carbon credits. High standardizability, clear oracle, strong liquidity demand.
- **Conditional fit:** single-property real estate (legal/registry fragmentation), illiquid commodities (storage/provenance), equity (heavy securities law).
- **Weak fit:** assets with no reliable attestation source, no legal wrapper possible, or no incremental liquidity benefit.

## Pitfall
Do **not** present a menu of use cases as the answer. Choose one, justify it, and mention adjacencies only as expansion paths.
