import {createConfig, http} from "wagmi";
import {sepolia} from "wagmi/chains";
import {injected} from "wagmi/connectors";
import {defineChain} from "viem";

/** Local anvil chain (kept for the local end-to-end demo). */
export const anvil = defineChain({
    id: 31337,
    name: "Anvil",
    nativeCurrency: {name: "Ether", symbol: "ETH", decimals: 18},
    rpcUrls: {default: {http: ["http://127.0.0.1:8546"]}},
});

export const wagmiConfig = createConfig({
    chains: [sepolia, anvil],
    connectors: [injected()],
    transports: {
        [sepolia.id]: http(),
        [anvil.id]: http("http://127.0.0.1:8546"),
    },
});

declare module "wagmi" {
    interface Register {
        config: typeof wagmiConfig;
    }
}
