# Foundry Project Layout

## Directory Structure

```
.
├── foundry.toml
├── remappings.txt
├── .env                  # gitignored
├── .gitignore
├── lib/                  # forge-installed dependencies
│   ├── openzeppelin-contracts/
│   └── chainlink-evm/    # Solidity contracts (Functions/CCIP); NOT `chainlink` (node repo)
├── src/
│   ├── ReceivableRegistry.sol
│   ├── FundingVault.sol
│   ├── ComplianceModules.sol
│   ├── ChainlinkAttestor.sol
│   ├── token/
│   │   └── ReceivaToken.sol      # ERC-3643 permissioned token
│   └── interfaces/
├── script/
│   └── Deploy.s.sol
└── test/
    ├── ReceivableRegistry.t.sol
    └── Fork.t.sol                # fork test against Sepolia
```

## Setup Commands

```bash
forge init --no-git .
forge install OpenZeppelin/openzeppelin-contracts
forge install smartcontractkit/chainlink-evm   # Solidity contracts; NOT smartcontractkit/chainlink
```

## remappings.txt

```
@openzeppelin/contracts/=lib/openzeppelin-contracts/contracts/
@chainlink/contracts/=lib/chainlink-evm/contracts/
```

## Build / Test / Deploy

```bash
forge build
forge test
forge test --fork-url $SEPOLIA_RPC_URL
forge script script/Deploy.s.sol --rpc-url $SEPOLIA_RPC_URL --broadcast --verify
```

## Notes
- `.gitignore` must include `.env`, `out/`, `cache/`, `broadcast/`.
- Use `--verify` with an Etherscan/Basescan API key for contract verification.
