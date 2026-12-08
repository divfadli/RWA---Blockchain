# Deploying from GitHub Actions

**Short answer: yes.** GitHub Actions can deploy to a testnet. GitHub runs the command;
the transaction is signed by a key stored in repository secrets and broadcast from the
runner. `cast` (the transaction tool) runs on the runner, and GitHub is not a wallet.
The key is **hot** — treat it as such.

## When this is appropriate

| Use case | OK? |
|---|---|
| Testnet (Sepolia / Base Sepolia) | ✅ Yes |
| Repeated CI preview deployments | ✅ Yes (per-PR ephemeral key) |
| Mainnet | ❌ No — use a hardware wallet, multisig, or a deployer service |

## Setup

1. Create a **dedicated throwaway deployer key** for testnet. Never reuse it anywhere.
2. Fund it on the target chain (Sepolia faucet).
3. Add repository secrets (Settings → Secrets and variables → Actions):

| Secret | Purpose |
|---|---|
| `DEPLOYER_PRIVATE_KEY` | the throwaway testnet key |
| `SEPOLIA_RPC_URL` | Sepolia RPC (Alchemy/Infura/public) |
| `BASE_SEPOLIA_RPC_URL` | Base Sepolia RPC (optional) |
| `USDC_ADDRESS` | settlement token on the target chain |
| `IDENTITY_REGISTRY` | deployed T-REX registry (blank + use the mock checkbox for demos) |
| `CHAINLINK_FUNCTIONS_ROUTER` | **required** — the Functions router; the only address allowed to deliver attestations |
| `CHAINLINK_DON_ID` | **required** — the DON id for the target chain |
| `CHAINLINK_SUBSCRIPTION_ID` | the funded Functions subscription |
| `CCIP_ROUTER` | CCIP router on the target chain (optional) |
| `ETHERSCAN_API_KEY` / `BASESCAN_API_KEY` | contract verification |

4. Create a GitHub **Environment** named `sepolia` (Settings → Environments) and add
   **required reviewers**. The workflow attaches to it, so a human must approve each run.

## Running it

Actions → **Deploy to testnet** → *Run workflow*:

- `network`: `sepolia` or `base-sepolia`
- `use_mock_identity` / `use_mock_usdc`: only for demos
- `confirm`: you must type **`deploy`** — otherwise the job is skipped

## What the workflow does

1. **Gate** — refuses to run unless `confirm == "deploy"`.
2. **Preflight** — derives the deployer address with `cast wallet address`, reads its
   balance, and fails if the RPC secret is empty, the account is unfunded, or
   `CHAINLINK_FUNCTIONS_ROUTER` / `CHAINLINK_DON_ID` are missing. Without those two the
   deployer would become the attestation authority.
3. **Simulate** — `forge script ... -vv` with no `--broadcast`, so a revert is caught
   before any transaction is sent.
4. **Broadcast** — `forge script ... --broadcast --verify`.
5. **Artifacts** — uploads `broadcast/` (addresses + tx hashes) with 90-day retention.
6. **Summary** — writes the chain, commit SHA, and broadcast JSON to the run summary.

## After deployment

```bash
python scripts/sync-addresses.py \
  --broadcast broadcast/Deploy.s.sol/11155111/run-latest.json \
  --subgraph-url https://api.studio.thegraph.com/query/<id>/receiva/version/latest
```

Then deploy the subgraph and point the frontend at it (`frontend/src/config.ts`).

## Hardening the workflow further

- Pin actions by commit SHA rather than tag.
- Scope the environment to specific branches (`main` only).
- Rotate `DEPLOYER_PRIVATE_KEY` after each use if you are paranoid.
- For mainnet, move signing to a hardware wallet / Safe multisig — never a CI secret.
