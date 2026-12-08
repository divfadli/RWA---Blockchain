import {QueryClient, QueryClientProvider} from "@tanstack/react-query";
import {WagmiProvider} from "wagmi";
import {wagmiConfig} from "./wagmi";
import {ConnectButton} from "./ui";
import {VaultDashboard} from "./VaultDashboard";
import "./styles.css";

const queryClient = new QueryClient();

export default function App() {
    return (
        <WagmiProvider config={wagmiConfig}>
            <QueryClientProvider client={queryClient}>
                <div className="app">
                    <header>
                        <div>
                            <h1>Receiva</h1>
                            <p className="muted">Onchain RWA · tokenized receivables · Sepolia</p>
                        </div>
                        <ConnectButton />
                    </header>
                    <VaultDashboard />
                    <footer className="muted">
                        Not audit-ready. Testnet demonstration only — see <code>docs/AUDIT.md</code>.
                    </footer>
                </div>
            </QueryClientProvider>
        </WagmiProvider>
    );
}
