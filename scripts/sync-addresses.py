#!/usr/bin/env python3
"""Sync deployed contract addresses into the off-chain configs.

Reads a Foundry broadcast artifact and writes:
  - subgraph/subgraph.yaml  (source addresses + startBlock + network)
  - frontend/src/config.ts  (addresses + usdc + subgraphUrl)

Usage:
  python scripts/sync-addresses.py [--broadcast broadcast/Deploy.s.sol/31337/run-latest.json]
                                   [--network sepolia] [--subgraph-url https://...]

Run after `forge script ... --broadcast`. Idempotent: safe to re-run.
"""
from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

# subgraph datasource name -> contract name emitted in the broadcast artifact
SUBGRAPH_SOURCES = {
    "ReceivableRegistry": "ReceivableRegistry",
    "FundingVault": "FundingVault",
    "DistributionWaterfall": "DistributionWaterfall",
    "ProofOfReserve": "ProofOfReserve",
    "ReceivaToken": "ReceivaToken",
}

# frontend config key -> contract name
FRONTEND_KEYS = {
    "receivaToken": "ReceivaToken",
    "fundingVault": "FundingVault",
    "receivableRegistry": "ReceivableRegistry",
    "distributionWaterfall": "DistributionWaterfall",
    "proofOfReserve": "ProofOfReserve",
    "priceOracle": "PriceOracle",
    "compliance": "ModularCompliance",
}

# chainId -> subgraph network name (Graph Studio convention)
CHAIN_NETWORK = {
    1: "mainnet",
    11155111: "sepolia",
    84532: "base-sepolia",
    8453: "base",
    42161: "arbitrum-one",
    421614: "arbitrum-sepolia",
    31337: "sepolia",  # local anvil mirrors the target; set --network explicitly
}


def load_addresses(path: Path) -> tuple[dict[str, str], int, int]:
    """Return (contractName -> address, chainId, startBlock). First deployment wins."""
    data = json.loads(path.read_text())
    addrs: dict[str, str] = {}
    for tx in data.get("transactions", []):
        name = tx.get("contractName")
        addr = tx.get("contractAddress")
        if name and addr and name not in addrs:
            addrs[name] = addr.lower()

    chain = int(data.get("chain", 0))
    blocks = []
    for r in data.get("receipts", []):
        b = r.get("blockNumber")
        if b is not None:
            blocks.append(int(str(b), 16) if isinstance(b, str) else int(b))
    start_block = min(blocks) if blocks else 0
    return addrs, chain, start_block


def patch_subgraph(addrs: dict[str, str], network: str, start_block: int) -> int:
    path = ROOT / "subgraph" / "subgraph.yaml"
    text = path.read_text()
    # Split by datasource blocks (indentation-agnostic: matches "  - kind: ethereum/contract").
    blocks = re.split(r"(?=^\s*- kind: ethereum/contract)", text, flags=re.M)
    patched = 0
    for i, block in enumerate(blocks):
        m = re.search(r"^\s*name: (\w+)$", block, flags=re.M)
        if not m:
            continue
        name = m.group(1)
        contract = SUBGRAPH_SOURCES.get(name)
        if not contract or contract not in addrs:
            continue
        block = re.sub(r'(\n\s*address: ")[^"]*(")', rf"\g<1>{addrs[contract]}\g<2>", block, count=1)
        block = re.sub(r"^(\s*)startBlock: \d+", rf"\g<1>startBlock: {start_block}", block, flags=re.M)
        block = re.sub(r"^(\s*)network: \S+", rf"\g<1>network: {network}", block, flags=re.M)
        blocks[i] = block
        patched += 1
    path.write_text("".join(blocks))
    return patched


def patch_frontend(addrs: dict[str, str], subgraph_url: str, usdc: str | None) -> int:
    path = ROOT / "frontend" / "src" / "config.ts"
    text = path.read_text()
    patched = 0
    for key, contract in FRONTEND_KEYS.items():
        addr = addrs.get(contract)
        if not addr:
            continue
        text, n = re.subn(
            rf'({key}: ")[^"]*(")',
            rf"\g<1>{addr}\g<2>",
            text,
            count=1,
        )
        patched += n
    if usdc:
        text, n = re.subn(r'(usdc: ")[^"]*(")', rf"\g<1>{usdc}\g<2>", text, count=1)
        patched += n
    text, n = re.subn(r'(subgraphUrl: ")[^"]*(")', rf"\g<1>{subgraph_url}\g<2>", text, count=1)
    patched += n
    path.write_text(text)
    return patched


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--broadcast", default="broadcast/Deploy.s.sol/31337/run-latest.json")
    ap.add_argument("--network", default=None, help="subgraph network name (default: from chain id)")
    ap.add_argument(
        "--subgraph-url",
        default="https://api.studio.thegraph.com/query/0/receiva/version/latest",
    )
    ap.add_argument("--usdc", default=None, help="override settlement token address")
    ap.add_argument(
        "--allow-ephemeral",
        action="store_true",
        help="permit patching with a local/anvil chain (addresses are not permanent)",
    )
    args = ap.parse_args()

    bpath = ROOT / args.broadcast
    if not bpath.exists():
        print(f"error: broadcast artifact not found: {bpath}", file=sys.stderr)
        print("run `forge script script/Deploy.s.sol --broadcast` first.", file=sys.stderr)
        return 1

    addrs, chain, start_block = load_addresses(bpath)

    # Refuse to bake ephemeral local chain addresses into deploy configs unless asked.
    if chain == 31337 and not args.allow_ephemeral:
        print(
            "error: broadcast is from a local anvil chain (31337) - addresses are not permanent.\n"
            "       deploy to a real testnet first, or pass --allow-ephemeral for a local demo.",
            file=sys.stderr,
        )
        return 2

    network = args.network or CHAIN_NETWORK.get(chain)
    if not network:
        print(f"error: unknown chain id {chain}; pass --network explicitly.", file=sys.stderr)
        return 1

    print(f"read {len(addrs)} contracts from {args.broadcast} (chain {chain}, startBlock {start_block})")
    print(f"target network: {network}")

    n1 = patch_subgraph(addrs, network, start_block)
    n2 = patch_frontend(addrs, args.subgraph_url, args.usdc)
    print(f"patched {n1} subgraph datasource(s), {n2} frontend field(s)")

    missing = [c for c in SUBGRAPH_SOURCES.values() if c not in addrs]
    if missing:
        print(f"warning: not deployed/found: {', '.join(missing)}", file=sys.stderr)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
