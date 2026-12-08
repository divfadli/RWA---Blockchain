# Toolkit Review — Bundled Templates

**Scope:** the assets shipped by `rwa-tokenization-blueprint` and `rwa-contract-scaffold`.
**Method:** staged the blueprint contracts + scaffold `Deploy.s.sol` into a throwaway Foundry
project and ran `forge build` — i.e. **actually compiled the templates**, not just reviewed them.

> Internal check. The templates remain **not audit-ready**.

## Findings

| # | Severity | Finding | At fault | Fix |
|---|----------|---------|----------|-----|
| 1 | **Critical** | Templates could never compile: `@chainlink/contracts` was resolved to `smartcontractkit/chainlink`, which is the **node monorepo and contains no Solidity contracts** (no `contracts/` dir). | `remappings.txt` guidance + `Deploy.s.sol` deps | Use **`smartcontractkit/chainlink-evm`**; remap `@chainlink/contracts/=lib/chainlink-evm/contracts/` |
| 2 | **High** | `ReceivableRegistry`'s inline `IChainlinkAttestor.attestation` declared 3 returns but documented only 2 `@return` tags → hard compiler error (5856). | blueprint `ReceivableRegistry.sol` | One `@return` per return value |
| 3 | **High** | The blueprint `ChainlinkAttestor` lacked `attestation(...)`, which `ReceivableRegistry` calls — copying both templates produced an incompatible pair. | blueprint `ChainlinkAttestor.sol` | Implement `attestation` returning `(valid, faceValue, maturity)` |
| 4 | **High** | Scaffold `Deploy.s.sol` used `msg.sender` inside `startBroadcast`, which reverts on a real deploy, and had no mock mode / extractable `deploy()`. | scaffold `Deploy.s.sol` | `vm.addr(pk)`, `deploy(...)` helper, `USE_MOCK_*` support |
| 5 | **High** | Blueprint `ReceivableRegistry` omitted the **maturity lifecycle** entirely (`markMatured`/`needsSettlement`/`setKeeper`/`assetCount`), so the Automation pattern had no support in the template. | blueprint `ReceivableRegistry.sol` | Added the lifecycle + `MaturityKeeper.sol` asset, wired in the deploy template |

## Verified after fixes

```
staged project (blueprint contracts + scaffold template)
  forge build -> Compiler run successful (benign warnings only)
```

The remaining warnings are empty compliance-module hook bodies (intentional no-ops) and one
unused parameter — not defects.

## Note on the two `ChainlinkAttestor` variants

- **Blueprint asset** (`assets/contracts/ChainlinkAttestor.sol`): inherits Chainlink's
  `FunctionsClient` (`v1_0_0`), 3-arg constructor `(router, donId, subscriptionId)`. Use this in
  a scaffolded project that installs `chainlink-evm`.
- **This repo's `src/ChainlinkAttestor.sol`**: a deliberately **self-contained 4-arg** variant
  `(owner, donForwarder, donId, subscriptionId)` so the MVP compiles without the Chainlink package.

They are **not** interchangeable. A scaffolded project uses the blueprint asset + the scaffold
template together; this repo uses its own `src/` variant with `script/Deploy.s.sol`.
