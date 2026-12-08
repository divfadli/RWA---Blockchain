# Deployment Runbook — Receiva MVP

How to deploy the RWA MVP. **Not audit-ready** — testnet/experiment only until an audit
is recorded (see `AUDIT.md`).

## Prerequisites

- Foundry installed (`forge`, `cast`, `anvil`).
- Dependencies installed: `forge install foundry-rs/forge-std OpenZeppelin/openzeppelin-contracts`.
- A funded deployer key on the target network.
- For real-chain deploys: a `USDC_ADDRESS` and (optional) `IDENTITY_REGISTRY`.

## Environment

Copy `.env.example` → `.env` and fill in. Relevant variables:

| Variable | Purpose |
|---|---|
| `PRIVATE_KEY` | Deployer key (never commit; use a throwaway testnet key) |
| `SEPOLIA_RPC_URL` / `BASE_SEPOLIA_RPC_URL` | RPC endpoints |
| `USDC_ADDRESS` | Real settlement stablecoin (omit if using `USE_MOCK_USDC`) |
| `IDENTITY_REGISTRY` | Deployed T-REX / ONCHAINID registry (omit if using `USE_MOCK_IDENTITY`) |
| `USE_MOCK_USDC` / `USE_MOCK_IDENTITY` | Deploy mocks for local / demo runs |
| `CHAINLINK_FUNCTIONS_ROUTER` | The Functions router; **only it** can deliver attestations (defaults to the deployer locally) |
| `CHAINLINK_DON_ID` / `CHAINLINK_SUBSCRIPTION_ID` | Chainlink Functions config |
| `NEW_OWNER` / `OWNED_CONTRACTS` | Two-step ownership handover to a timelock/multisig |

## 1. Local dry run (no funds, no network)

```bash
anvil --port 8546
# in another terminal:
PRIVATE_KEY=0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80 \
USE_MOCK_IDENTITY=true USE_MOCK_USDC=true \
forge script script/Deploy.s.sol --rpc-url http://127.0.0.1:8546 --broadcast
```

Expected: `ONCHAIN EXECUTION COMPLETE & SUCCESSFUL`, 12 contracts deployed
(mock USDC + mock identity + compliance + token + 5 modules + attestor + PoR + registry + vault + waterfall).

## 1b. Full end-to-end demo (one command)

Runs deploy → onboard → attest reserves → mint receivable → fund vault → deploy capital →
repay → settle, and shows compliance blocking an unverified transfer:

```bash
anvil --port 8546 &
PRIVATE_KEY=0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80 \
forge script script/Demo.s.sol --rpc-url http://127.0.0.1:8546 --broadcast
```

Expected summary:

```
=== Demo complete ===
Vault NAV (totalAssets): 104500000000   # 100k deposit + 4.5k yield
Vault deployed         : 0
Vault free capital     : 104500000000
Originator received    : 95000000000    # 95k funded (5% discount)
Token supply           : 100000000000
Unverified transfer blocked: true       # compliance enforced in the token layer
```

## 2. Testnet deploy (Sepolia)
```bash
cp .env.example .env   # fill PRIVATE_KEY, SEPOLIA_RPC_URL, USDC_ADDRESS, IDENTITY_REGISTRY
forge script script/Deploy.s.sol --rpc-url $SEPOLIA_RPC_URL --broadcast --verify
```

Sepolia USDC: `0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238`.

## 2b. Sync addresses into the subgraph + frontend

After a testnet deploy, propagate the new addresses automatically instead of hand-editing:

```bash
python scripts/sync-addresses.py \
  --broadcast broadcast/Deploy.s.sol/11155111/run-latest.json \
  --subgraph-url https://api.studio.thegraph.com/query/<id>/receiva/version/latest
```

It writes each contract address + `startBlock` into `subgraph/subgraph.yaml` and the
addresses + `subgraphUrl` into `frontend/src/config.ts`. The network name is derived from
the chain id (mainnet / sepolia / base-sepolia / base / arbitrum-*). It **refuses** to patch
from a local anvil chain (31337) unless you pass `--allow-ephemeral` — local addresses are
not permanent. Re-running is idempotent.

## 3. Post-deploy configuration (required)

The deploy script wires the contracts but does **not** configure policy. Immediately after:

1. **Onboard identities** — register investor/originator wallets on the `IdentityRegistry`
   (KYC claims, accreditation, country).
2. **Country policy** — `CountryRestrictModule.setCountryBlocked(code, true)` for disallowed
   jurisdictions.
3. **Caps** — `MaxHoldersModule.setMaxHolders(n)` / `MaxBalanceModule.setMaxBalance(n)`
   (0 = unlimited).
4. **Reserve updater** — `ProofOfReserve.updater` starts as the deployer and must be moved
   to the live DON forwarder via `setUpdater` before the feed is trusted.
5. **Chainlink Functions** — create/fund the subscription, set `CHAINLINK_FUNCTIONS_ROUTER`,
   and call `attestor.requestAttestation(assetId, source, args)`. Only the router can fulfill.
6. **Accreditation source** — pick one: configure an ONCHAINID claim
   (`adapter.setAccreditationClaim(trustedIssuer, topic)`) or enable the operator fallback
   (`adapter.setOperatorAccreditation(true)` then `setOperatorAccredited`). The fallback is
   **off by default** and is reported per wallet by `accreditationSourceOf`.
7. **Ownership** — hand every admin contract to a timelock/multisig with
   `script/TransferOwnership.s.sol`, then have the new owner call `acceptOwnership()`.
   Until then the deployer key is a single point of failure.

## 4. Verify deployment

```bash
# Read back key wiring
cast call <VAULT> "asset()(address)" --rpc-url $SEPOLIA_RPC_URL
cast call <VAULT> "settlement()(address)" --rpc-url $SEPOLIA_RPC_URL
cast call <COMPLIANCE> "boundToken()(address)" --rpc-url $SEPOLIA_RPC_URL
cast call <TOKEN> "reserveOracle()(address)" --rpc-url $SEPOLIA_RPC_URL
```

Or run the smoke test, which asserts all of this against a fresh deploy:

```bash
forge test --match-contract DeploySmokeTest -vv
```

## 5. Known deploy constraints

- `msg.sender` cannot be used inside a `broadcast`; the script derives the deployer from
  `vm.addr(pk)`. Keep it that way.
- `ChainlinkAttestor` rejects a **zero** router; for local runs the deployer stands in as
  the router so the stack deploys without a network dependency.
- Every admin contract is `Ownable2Step`: `transferOwnership` only starts the handover and
  the new owner must `acceptOwnership()`. A typo leaves the old owner in charge instead of
  bricking the system.
- Deploy order is enforced by the script: identity → compliance → token → registry → vault
  → attestor → waterfall, then wiring.

## 6. Rollback / recovery

- Contracts are immutable; a bad deploy is a **new deploy** plus re-onboarding.
- Keep `broadcast/Deploy.s.sol/<chainId>/run-latest.json` as the record of addresses.
- Never reuse a production reserve updater key on a testnet deploy.
