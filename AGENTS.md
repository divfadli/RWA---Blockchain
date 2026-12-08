# AGENTS.md

## What this workspace is

A **Real-World Asset (RWA) tokenization** workspace on the Ethereum ecosystem. It holds a working Foundry MVP at the repo root (permissioned ERC-3643-style token + ERC-4626 funding vault + Proof-of-Reserve + Chainlink attestations; see `README.md`) plus the design/review tooling listed below.

Expected end state: a Foundry or Hardhat project implementing a permissioned RWA MVP (ERC-3643 security token + ERC-4626 funding vault + Chainlink oracles) deployed to Sepolia → Base Sepolia → an L2 mainnet.

## Working in this workspace

- **Planning an RWA project?** Use the `rwa-tokenization-blueprint` skill — source of truth for the 4-stage workflow (use case → architecture → compliance → MVP roadmap) and its quality checklist. There is also an `rwa-architect` subagent that runs that workflow in isolation and returns only the blueprint.
- **Turning a blueprint into code?** Use the `rwa-contract-scaffold` skill — it generates a compilable Foundry or Hardhat project (deploy scripts + testnet config). It never produces audit-ready code.
- **Reviewing an RWA design or codebase?** Use the `rwa-compliance-review` skill — it audits against the known compliance/legal/ERC-4626 failure modes and returns a prioritized findings list.
- **Pitching an RWA project?** Use the `rwa-pitch-deck` prompt to reformat a blueprint into slide-by-slide content.
- **Do not invent conventions.** Confirm the stack (Foundry vs Hardhat, network) with the user before scaffolding. The repo root now holds a working Foundry MVP (see README): `forge build`, `forge test`.

## Conventions for any Solidity / RWA work

- Follow [`.github/instructions/solidity-rwa.instructions.md`](./.github/instructions/solidity-rwa.instructions.md) — it enforces compliance-in-the-token-layer, one-job-per-contract, standard selection, and named Chainlink triggers for any `**/*.sol`.
- **The token is a legal claim, not a synthetic.** Any asset must name its legal vehicle (SPV/trust/title holder) and the token's legal characterization.

## Caveats

- **All RWA contracts in this workspace are NOT audit-ready** until an audit is recorded — this includes the MVP blueprint templates under `.github/skills/rwa-tokenization-blueprint/assets/contracts/`. Do not present them as production code. Any mainnet pilot requires a third-party audit first. See `docs/AUDIT.md` for the audit handoff scope.

## Build & test

- `forge build` and `forge test` (Foundry; toolchain in `lib/`). Stateful invariants run via
  `forge test --match-contract VaultInvariantTest`. CI lives in `.github/workflows/ci.yml`.

## Platform

- Developer OS is **Windows**; prefer PowerShell-compatible commands unless the user says otherwise.
