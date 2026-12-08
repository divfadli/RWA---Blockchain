// App configuration. Fill these after deploying (see docs/DEPLOY.md) and deploying the
// subgraph (see subgraph/README.md).

export const CONFIG = {
    /** Deployed contract addresses (Sepolia by default) — replace after `forge script ... --broadcast`. */
    addresses: {
        receivaToken: "0x0000000000000000000000000000000000000000",
        fundingVault: "0x0000000000000000000000000000000000000000",
        receivableRegistry: "0x0000000000000000000000000000000000000000",
        distributionWaterfall: "0x0000000000000000000000000000000000000000",
        proofOfReserve: "0x0000000000000000000000000000000000000000",
        priceOracle: "0x0000000000000000000000000000000000000000",
        compliance: "0x0000000000000000000000000000000000000000",
    },
    /** GraphQL endpoint of the deployed subgraph. */
    subgraphUrl: "https://api.studio.thegraph.com/query/0/receiva/version/latest",
    /** Settlement asset (USDC on Sepolia). */
    usdc: "0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238",
    usdcDecimals: 6,
} as const;

export type Address = `0x${string}`;
