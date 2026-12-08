import {HardhatUserConfig} from "hardhat/config";
import "@nomicfoundation/hardhat-toolbox";
import "dotenv/config";

const config: HardhatUserConfig = {
    solidity: {
        version: "0.8.24",
        settings: {
            optimizer: {enabled: true, runs: 200},
        },
    },
    networks: {
        sepolia: {
            url: process.env.SEPOLIA_RPC_URL ?? "",
            accounts: process.env.PRIVATE_KEY ? [process.env.PRIVATE_KEY] : [],
        },
        baseSepolia: {
            url: process.env.BASE_SEPOLIA_RPC_URL ?? "",
            accounts: process.env.PRIVATE_KEY ? [process.env.PRIVATE_KEY] : [],
        },
        hardhat: {
            forking: process.env.SEPOLIA_RPC_URL ? {url: process.env.SEPOLIA_RPC_URL} : undefined,
        },
    },
    etherscan: {
        apiKey: {
            sepolia: process.env.ETHERSCAN_API_KEY ?? "",
            baseSepolia: process.env.BASESCAN_API_KEY ?? "",
        },
    },
};

export default config;
