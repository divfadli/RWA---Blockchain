# Hardhat Project Layout

## Directory Structure

```
.
├── hardhat.config.ts
├── package.json
├── tsconfig.json
├── .env                  # gitignored
├── contracts/
│   ├── ReceivableRegistry.sol
│   ├── FundingVault.sol
│   ├── ComplianceModules.sol
│   ├── ChainlinkAttestor.sol
│   ├── token/
│   │   └── ReceivaToken.sol      # ERC-3643 permissioned token
│   └── interfaces/
├── scripts/
│   └── deploy.ts
└── test/
    ├── ReceivableRegistry.test.ts
    └── Fork.test.ts              # fork test against Sepolia
```

## Setup Commands

```bash
npm init -y
npm i -D hardhat @nomicfoundation/hardhat-toolbox dotenv
npm i @openzeppelin/contracts @chainlink/contracts
npx hardhat init   # choose TypeScript
```

## Build / Test / Deploy

```bash
npx hardhat compile
npx hardhat test
npx hardhat run scripts/deploy.ts --network sepolia
npx hardhat run scripts/deploy.ts --network baseSepolia
```

## Notes
- `.gitignore` must include `.env`, `artifacts/`, `cache/`, `typechain-types/`.
- Use `hardhat-verify` (in the toolbox) with an Etherscan/Basescan API key.
- Fork test: configure a `hardhat` network entry with `forking: { url: process.env.SEPOLIA_RPC_URL }`.
