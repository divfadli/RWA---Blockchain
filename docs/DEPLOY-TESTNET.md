# Deploying to a real testnet (P3 runbook)

This is the operator checklist for the **first real testnet deploy** (Sepolia → Base
Sepolia). Everything in it has been rehearsed locally against anvil; the only steps that
cannot be rehearsed without credentials are the RPC broadcast and the contract
verification.

> **Not audit-ready.** A testnet deploy is for demos and integration testing. No mainnet
> deployment until a third-party audit is recorded and findings remediated.

## 0. What the rehearsal already proved

Verified against a local anvil chain (chain id 31337):

| Step | Result |
|---|---|
| `forge script script/Deploy.s.sol --broadcast` | 17 contracts deployed, `ONCHAIN EXECUTION COMPLETE & SUCCESSFUL` |
| `attestor.router()` | the configured router (deployer, local only) |
| `vault.asset()` / `vault.settlement()` | wired to the settlement token / waterfall |
| `compliance.modulesLength()` | `5` (country, accreditation, lockup, max-holders, max-balance) |
| `waterfall.distributor()` | the CCIP receiver |
| `forge script ...` without `--broadcast` | `SIMULATION COMPLETE` (the step CI uses to catch reverts) |
| `scripts/sync-addresses.py` | refuses chain 31337 without `--allow-ephemeral`; patches 5 subgraph sources + 8 frontend fields when allowed |

What the rehearsal **cannot** prove: that your RPC, deployer balance, USDC address, T-REX
registry, and Chainlink router/DON id are correct for Sepolia. Those are the steps below.

## 1. Prerequisites

You need five values. Four of them must be looked up, never guessed.

| Value | Where it comes from |
|---|---|
| `SEPOLIA_RPC_URL` | Alchemy / Infura / a public endpoint |
| `PRIVATE_KEY` | a **throwaway** testnet key, funded from a Sepolia faucet |
| `USDC_ADDRESS` | the official Circle USDC on Sepolia (check the Circle docs, do not type from memory) |
| `IDENTITY_REGISTRY` | a deployed T-REX/ONCHAINID registry; for a demo set `USE_MOCK_IDENTITY=true` instead |
| `CHAINLINK_FUNCTIONS_ROUTER` + `CHAINLINK_DON_ID` + `CHAINLINK_SUBSCRIPTION_ID` | the Chainlink Functions docs for Sepolia; create + fund the subscription |

`ETHERSCAN_API_KEY` is optional but without it the `--verify` step fails.

The deploy script now **refuses to run on a live chain** without
`CHAINLINK_FUNCTIONS_ROUTER` and `CHAINLINK_DON_ID`. That guard exists because an unset
router makes the *deployer* the attestation authority — anyone with the deployer key could
mint attestations. Local chains (31337 / 1337) are exempt.

## 2. Configure

```bash
cp .env.example .env      # PowerShell: Copy-Item .env.example .env
# edit .env and fill in the five values above
set -a && . ./.env && set +a    # PowerShell: see the note below
```

PowerShell equivalent: `Get-Content .env | ForEach-Object { if ($_ -match '^([^#=]+)=(.*)$')
{ Set-Item -Path "env:$($matches[1])" -Value $matches[2] } }`

## 3. Simulate, then broadcast

Always simulate first. It costs nothing and catches a revert, a bad key, or a missing
configuration before a single transaction is sent.

```bash
# 1. Simulate (no transactions sent)
forge script script/Deploy.s.sol --rpc-url "$SEPOLIA_RPC_URL" -vv

# 2. Broadcast + verify
forge script script/Deploy.s.sol --rpc-url "$SEPOLIA_RPC_URL" --broadcast --verify -vv
```

Expected tail: `ONCHAIN EXECUTION COMPLETE & SUCCESSFUL`, then
`broadcast/Deploy.s.sol/11155111/run-latest.json`.

If `--verify` fails on a flaky explorer, re-run verification separately:

```bash
forge verify-contract <address> src/FundingVault.sol:FundingVault \
  --chain sepolia --etherscan-api-key "$ETHERSCAN_API_KEY"
```

## 4. Read back the wiring (do not trust the log)

```bash
RPC=$SEPOLIA_RPC_URL
jq -r '.transactions[] | select(.transactionType=="CREATE") | "\(.contractName) \(.contractAddress)"' \
  broadcast/Deploy.s.sol/11155111/run-latest.json

cast call <ATTESTOR> "router()(address)"        --rpc-url $RPC   # must be the Chainlink router
cast call <VAULT>    "asset()(address)"         --rpc-url $RPC   # must be USDC
cast call <VAULT>    "settlement()(address)"    --rpc-url $RPC   # must be the waterfall
cast call <COMPLIANCE> "modulesLength()(uint256)" --rpc-url $RPC # must be 5
cast call <TOKEN>    "reserveOracle()(address)" --rpc-url $RPC   # must be the PoR feed
```

On a live chain `attestor.router()` must **not** equal the deployer. If it does, the
guard was bypassed and attestations are unsigned by a DON.

## 5. Post-deploy configuration

1. **Proof of Reserve** — `por.setUpdater(<DON forwarder>)`; until then the deployer is the
   updater. `por.updateReserves(...)` must be called before any issuance or lending, or the
   reserve gate blocks both.
2. **Compliance policy** — `CountryRestrictModule.setCountryBlocked(...)`,
   `MaxHoldersModule.setMaxHolders(...)`, `MaxBalanceModule.setMaxBalance(...)`,
   `TransferLockModule.setLock(...)`.
3. **Accreditation source** — pick one:
   - onchain: `adapter.setAccreditationClaim(<trustedIssuer>, <topic>)`
   - operator fallback: `adapter.setOperatorAccreditation(true)`, then
     `adapter.setOperatorAccredited(wallet, true)`

   The fallback is off by default and `accreditationSourceOf(wallet)` reports `1`
   (ONCHAINID) or `2` (operator).
4. **Ownership** — hand every admin contract to a timelock/multisig:

   ```bash
   NEW_OWNER=<timelock> OWNED_CONTRACTS=<a,b,c> forge script \
     script/TransferOwnership.s.sol --rpc-url "$SEPOLIA_RPC_URL" --broadcast
   ```

   Then, from the timelock/multisig, call `acceptOwnership()` on each address.
   **Until this is done the deployer key is a single point of failure.**

## 6. Indexing + frontend

```bash
python scripts/sync-addresses.py \
  --broadcast broadcast/Deploy.s.sol/11155111/run-latest.json \
  --subgraph-url https://api.studio.thegraph.com/query/<id>/receiva/version/latest
```

Then `npx graph deploy` in `subgraph/`, and rebuild the frontend so it picks up the new
addresses. Commit the patched `subgraph/subgraph.yaml` and `frontend/src/config.ts` —
those are real, permanent addresses (unlike an anvil patch).

## 7. Known failure modes

| Symptom | Cause |
|---|---|
| `DEPLOY: set CHAINLINK_FUNCTIONS_ROUTER ...` | guard working as designed; fill the env |
| `DEPLOY: set CHAINLINK_DON_ID ...` | same |
| `insufficient funds for gas * price + value` | deployer not funded on that chain |
| `ONCHAIN EXECUTION COMPLETE` but no `.json` | you forgot `--broadcast` |
| verification fails, deploy succeeds | explorer key missing/rate-limited; verify separately |
| `reserve gate` blocks mint/lend | `por.updateReserves` not called or stale |
