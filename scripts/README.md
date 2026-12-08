# Scripts

Helper scripts that are not part of the Solidity build.

| Script | Purpose |
|---|---|
| `sync-addresses.py` | Read a Foundry broadcast artifact and inject contract addresses + start block into `subgraph/subgraph.yaml` and `frontend/src/config.ts`. |
| `check-templates.sh` | Stage the bundled skill templates into a throwaway Foundry project and compile them — catches template rot (bad imports, mismatched constructors, invalid natspec). |

## `check-templates.sh`

The skills ship contract + deploy templates. They are not part of the main build, so
nothing would notice if they stopped compiling. This script closes that gap:

```bash
bash scripts/check-templates.sh   # exit 0 = compiles, exit 1 = broken
```

It copies `rwa-tokenization-blueprint/assets/contracts/*.sol` plus the scaffold's
`Deploy.s.sol` into `.tmp-template-check/`, wires the repo's `lib/` remappings, builds,
and asserts:

- the deploy template targets the **3-arg** `FunctionsClient` attestor (the self-contained
  4-arg variant in `src/` is not interchangeable);
- the registry template exposes `markMatured` / `needsSettlement` / `setKeeper` / `assetCount`;
- a `MaturityKeeper` created in the deploy template is actually assigned the keeper role.

CI runs it in the `templates` job.

> Validated both ways: it fails (exit 1) on deliberately broken templates — including a
> removed `setKeeper` call — and passes (exit 0) on the shipped ones.

## `sync-addresses.py`

Run after `forge script ... --broadcast`:

```bash
python scripts/sync-addresses.py \
  --broadcast broadcast/Deploy.s.sol/11155111/run-latest.json \
  --subgraph-url https://api.studio.thegraph.com/query/<id>/receiva/version/latest
```

Options:

| Flag | Default | Meaning |
|---|---|---|
| `--broadcast` | `broadcast/Deploy.s.sol/31337/run-latest.json` | Foundry broadcast artifact |
| `--network` | derived from chain id | subgraph network name |
| `--subgraph-url` | a placeholder Studio URL | endpoint written to the frontend config |
| `--usdc` | unchanged | override the settlement token address |
| `--allow-ephemeral` | off | permit patching from a local anvil (chain 31337) |

Behaviour:

- Takes the **first** deployment of each contract name (handles re-deploys in one run).
- `startBlock` = minimum block across the run's receipts.
- **Fails** on a local chain unless `--allow-ephemeral` is passed.
- Idempotent — safe to run repeatedly.
