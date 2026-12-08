#!/usr/bin/env bash
# Verify the bundled skill templates actually compile.
#
# Stages the blueprint's contract assets + the scaffold's deploy script into a
# throwaway Foundry project and runs `forge build`. Catches template rot that a
# textual review cannot: wrong imports, mismatched constructors, bad natspec, etc.
#
# Usage: ./scripts/check-templates.sh
# Exit:  0 = templates compile, 1 = failure (details printed)

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STAGE="$ROOT/.tmp-template-check"
BP="$ROOT/.github/skills/rwa-tokenization-blueprint/assets/contracts"
SCAFFOLD="$ROOT/.github/skills/rwa-contract-scaffold/assets"

cleanup() { rm -rf "$STAGE"; }
trap cleanup EXIT

echo "==> Staging templates in $STAGE"
rm -rf "$STAGE"
mkdir -p "$STAGE"/{src/mocks,src/interfaces,script}

for f in "$BP"/*.sol; do cp "$f" "$STAGE/src/"; done
cp "$ROOT"/src/mocks/MockERC20.sol "$ROOT"/src/mocks/MockIdentityRegistry.sol "$STAGE/src/mocks/"
cp "$ROOT"/src/interfaces/IIdentityRegistry.sol "$STAGE/src/interfaces/"
cp "$SCAFFOLD/Deploy.s.sol" "$STAGE/script/"

cat > "$STAGE/foundry.toml" <<'TOML'
[profile.default]
src = "src"
out = "out"
libs = ["../lib"]
test = "test"
script = "script"
solc_version = "0.8.24"
optimizer = true
optimizer_runs = 200
via_ir = true
TOML

cat > "$STAGE/remappings.txt" <<'REMAPPINGS'
@openzeppelin/contracts/=../lib/openzeppelin-contracts/contracts/
@chainlink/contracts/=../lib/chainlink-evm/contracts/
forge-std/=../lib/forge-std/src/
REMAPPINGS

echo "==> Building staged templates"
cd "$STAGE"
set +e
forge build >/tmp/template-build.log 2>&1
BUILD_STATUS=$?
set -e

if [ "$BUILD_STATUS" -ne 0 ] || grep -q "Compiler run failed" /tmp/template-build.log; then
  echo "FAIL: templates do not compile"
  grep -E "^Error|error\[|Error \(" /tmp/template-build.log | head -20
  exit 1
fi

# The deploy template must reference the real constructor signatures.
if grep -q "new ChainlinkAttestor(deployer, donForwarder" "$SCAFFOLD/Deploy.s.sol"; then
  echo "FAIL: scaffold Deploy.s.sol calls the 4-arg (self-contained) attestor,"
  echo "      but the blueprint asset exposes the 3-arg FunctionsClient constructor."
  exit 1
fi

# The registry template must expose the maturity lifecycle the keeper depends on.
for fn in markMatured needsSettlement assetCount setKeeper; do
  if ! grep -q "function $fn" "$BP/ReceivableRegistry.sol"; then
    echo "FAIL: blueprint ReceivableRegistry is missing '$fn' (keeper integration broken)"
    exit 1
  fi
done

# If the deploy template wires a keeper, it must also assign the keeper role.
if grep -q "MaturityKeeper keeper = new MaturityKeeper" "$SCAFFOLD/Deploy.s.sol"; then
  if ! grep -q "registry.setKeeper(address(keeper))" "$SCAFFOLD/Deploy.s.sol"; then
    echo "FAIL: deploy template creates a MaturityKeeper but never assigns the keeper role"
    exit 1
  fi
fi

echo "OK: bundled templates compile"
