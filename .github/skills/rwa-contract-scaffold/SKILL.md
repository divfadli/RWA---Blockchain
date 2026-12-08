---
name: rwa-contract-scaffold
description: 'Turn an RWA blueprint into a compilable Foundry or Hardhat project with the permissioned-token contracts, deploy scripts, and Sepolia/Base Sepolia config. Use when: scaffolding an RWA smart-contract project; starting a new Foundry or Hardhat repo for tokenized assets; generating deploy scripts for ERC-3643 / ERC-4626 / ERC-721 registries; wiring Chainlink Functions/Feeds config; setting up .env, foundry.toml, hardhat.config.ts, or remappings; adding fork tests against Sepolia; or when the user says "scaffold the contracts", "set up the project", "implement the MVP", or "generate the Solidity project". Assumes a design already exists (from the rwa-tokenization-blueprint skill) and produces runnable project code — never presents it as audit-ready.'
argument-hint: 'Describe the target (e.g. "Foundry project for tokenized invoices on Base Sepolia")'
---

# RWA Contract Scaffold

Take a completed RWA blueprint and generate a **compilable, deployable** smart-contract project. This skill is the code-generation companion to `rwa-tokenization-blueprint` — that skill plans, this one builds.

## When to Use
- You have a blueprint (use case + architecture chosen) and want runnable code.
- Starting a new Foundry or Hardhat repo for a tokenized asset.
- Generating deploy scripts, config, and env for Sepolia → Base Sepolia → L2.
- Adding fork tests or Chainlink wiring to an existing RWA repo.

**Do NOT use** to design the project — run `rwa-tokenization-blueprint` first. If no blueprint exists, stop and ask for the use case, standards, and target network.

## Preconditions
Confirm these before generating anything:
1. **Framework:** Foundry or Hardhat (ask — do not assume).
2. **Target network(s):** e.g. Sepolia + Base Sepolia.
3. **Standards:** which contracts from the blueprint (ERC-3643 token, ERC-4626 vault, registry, compliance modules, oracle attestor).
4. **Settlement asset:** USDC/EURC address for the target chain.

If any are missing, ask. Follow [solidity-rwa.instructions.md](../../instructions/solidity-rwa.instructions.md) for all Solidity written here.

## Procedure

### 1. Scaffold the project skeleton
Use the layout matching the chosen framework:
- Foundry → [foundry-layout.md](./references/foundry-layout.md), config [foundry.toml](./assets/foundry.toml)
- Hardhat → [hardhat-layout.md](./references/hardhat-layout.md), config [hardhat.config.ts](./assets/hardhat.config.ts)

### 2. Place the contracts
Copy the contract skeletons from the blueprint skill's `assets/contracts/` into `src/` (Foundry) or `contracts/` (Hardhat):
`ReceivableRegistry.sol`, `FundingVault.sol`, `ComplianceModules.sol`, `ChainlinkAttestor.sol`.

Adjust imports to the OpenZeppelin / T-REX / Chainlink packages after `forge install` / `npm install`.

### 3. Add dependencies
- Foundry: `forge install OpenZeppelin/openzeppelin-contracts`.
- Chainlink Functions / CCIP: `forge install smartcontractkit/chainlink-evm` — **not**
  `smartcontractkit/chainlink`, which is the node monorepo and ships **no Solidity contracts**.
  Remap it as `@chainlink/contracts/=lib/chainlink-evm/contracts/`.
- ERC-3643: use the Tokeny **T-REX** suite (or a vetted fork). Do not hand-roll the identity/compliance registry.

### 4. Generate deploy scripts
Use [Deploy.s.sol](./assets/Deploy.s.sol) (Foundry) as the template. Deploy order matters: **identity → compliance → token → registry → vault → attestor**, then wire permissions.

**Keep constructor calls in step with the contracts you copy.** The template's `ChainlinkAttestor`
call uses the **3-arg** blueprint variant `(router, donId, subscriptionId)`. If you swap in a
self-contained attestor (e.g. one that also takes an owner + forwarder), update the call — a
mismatch is a compile error, not a runtime one.

**Foundry broadcast gotchas (both bite every time):**
- `msg.sender` is **invalid inside a `broadcast`** (it is the script contract, not the sender) —
  derive the deployer with `address deployer = vm.addr(pk)`.
- Extract the deploy sequence into a plain `function deploy(...) returns (Deployment memory)`
  so a smoke test can invoke it directly and assert the wiring; keep `run()` thin
  (read env → `startBroadcast` → `deploy` → `stopBroadcast`).
- Never pass a zero address to a contract that requires it (e.g. an oracle forwarder); default
  it to the deployer for demo/mock runs.

### 5. Configure environment
Copy [.env.example](./assets/.env.example) → `.env`. Fill `PRIVATE_KEY`, `SEPOLIA_RPC_URL`, `BASE_SEPOLIA_RPC_URL`, `USDC_ADDRESS`, `CHAINLINK_SUBSCRIPTION_ID`. Set `USE_MOCK_USDC`/`USE_MOCK_IDENTITY=true` for a local/demo run. Never commit `.env`; add it to `.gitignore`.

### 6. Build and verify
- `forge build` / `npx hardhat compile` must pass.
- Add a fork test in `test/` against Sepolia (`forge test --fork-url $SEPOLIA_RPC_URL`).
- Deploy to Sepolia: `forge script script/Deploy.s.sol --rpc-url $SEPOLIA_RPC_URL --broadcast`.
- **Always do a local dry run first** against `anvil` with mocks (`USE_MOCK_*`), then a real testnet deploy.

### 7. Report
List created files, the deploy command, and the next manual steps (fund Chainlink subscription, register identities, seed a test invoice).

## Quality Checklist
- [ ] Framework confirmed (not assumed).
- [ ] Project compiles (`forge build` / `hardhat compile`).
- [ ] Contract placement matches the framework's layout.
- [ ] `.env` is gitignored; no secrets in code.
- [ ] Deploy order: identity → compliance → token → registry → vault → attestor.
- [ ] At least one fork test against a testnet.
- [ ] NOT presented as audit-ready.

## Anti-Patterns
- Generating a project without confirming Foundry vs Hardhat.
- Hand-rolling ERC-3643 identity/compliance instead of using T-REX.
- Committing `.env` or hardcoding RPC keys / private keys.
- Deploying the vault before the compliance layer is wired.
- Calling the output "production-ready" — it never is without an audit.
