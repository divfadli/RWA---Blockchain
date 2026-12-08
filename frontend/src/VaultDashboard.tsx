import {useState} from "react";
import {useQuery} from "@tanstack/react-query";
import {useAccount, useReadContract, useReadContracts, useWriteContract, useWaitForTransactionReceipt} from "wagmi";
import {parseUnits} from "viem";
import {api} from "./subgraph";
import {CONFIG} from "./config";
import {vaultAbi, erc20Abi, porAbi} from "./abis";
import {fmt, fmtBps, short} from "./ui";

export function VaultDashboard() {
    const {address} = useAccount();

    // --- Onchain reads (source of truth for live state) ---
    const {data: totalAssets} = useReadContract({
        address: CONFIG.addresses.fundingVault,
        abi: vaultAbi,
        functionName: "totalAssets",
    });
    const {data: freeCapital} = useReadContract({
        address: CONFIG.addresses.fundingVault,
        abi: vaultAbi,
        functionName: "freeCapital",
    });
    const {data: totalDeployed} = useReadContract({
        address: CONFIG.addresses.fundingVault,
        abi: vaultAbi,
        functionName: "totalDeployed",
    });
    const {data: firstLoss} = useReadContract({
        address: CONFIG.addresses.fundingVault,
        abi: vaultAbi,
        functionName: "firstLossReserve",
    });
    const {data: reserves} = useReadContract({
        address: CONFIG.addresses.proofOfReserve,
        abi: porAbi,
        functionName: "reserves",
    });
    const {data: coverage} = useReadContract({
        address: CONFIG.addresses.proofOfReserve,
        abi: porAbi,
        functionName: "coverageBps",
        args: totalAssets ? [totalAssets] : undefined,
    });
    const {data: shares} = useReadContract({
        address: CONFIG.addresses.fundingVault,
        abi: vaultAbi,
        functionName: "balanceOf",
        args: address ? [address] : undefined,
    });
    const {data: maxWithdraw} = useReadContract({
        address: CONFIG.addresses.fundingVault,
        abi: vaultAbi,
        functionName: "maxWithdraw",
        args: address ? [address] : undefined,
    });
    const {data: allowance} = useReadContract({
        address: CONFIG.usdc,
        abi: erc20Abi,
        functionName: "allowance",
        args: address ? [address, CONFIG.addresses.fundingVault] : undefined,
    });

    // --- Onchain redemption queue: find MY pending requests (authoritative) ---
    const {data: queueHead} = useReadContract({
        address: CONFIG.addresses.fundingVault,
        abi: vaultAbi,
        functionName: "queueHead",
    });
    const {data: queueTail} = useReadContract({
        address: CONFIG.addresses.fundingVault,
        abi: vaultAbi,
        functionName: "withdrawQueueTail",
    });
    const head = queueHead ?? 0n;
    const tail = queueTail ?? 0n;
    const indices: bigint[] = [];
    for (let i = head; i < tail && indices.length < 50; i++) indices.push(i);

    const {data: queueReads} = useReadContracts({
        contracts: indices.map((i) => ({
            address: CONFIG.addresses.fundingVault,
            abi: vaultAbi,
            functionName: "requestAt" as const,
            args: [i] as const,
        })),
        query: {enabled: indices.length > 0},
    });

    const myRequests = (queueReads ?? [])
    .map((r, k) => ({index: indices[k], result: r.result as readonly [string, bigint, bigint, boolean] | undefined}))
    .filter(
        (r) => r.result && r.result[0].toLowerCase() === address?.toLowerCase() && !r.result[3] && r.result[2] > 0n
    );

    // --- Indexed history (from the subgraph) ---
    const {data: vaultHistory} = useQuery({queryKey: ["vault"], queryFn: api.vault});
    const {data: assets} = useQuery({queryKey: ["assets"], queryFn: api.assets});
    const {data: queue} = useQuery({queryKey: ["queue"], queryFn: api.queue});

    const {writeContract, data: txHash, isPending} = useWriteContract();
    const {isLoading: isMining} = useWaitForTransactionReceipt({hash: txHash});

    const [depositAmount, setDepositAmount] = useState("");

    function approve() {
        const amount = parseUnits(depositAmount || "0", CONFIG.usdcDecimals);
        writeContract({
            address: CONFIG.usdc,
            abi: erc20Abi,
            functionName: "approve",
            args: [CONFIG.addresses.fundingVault, amount],
        });
    }

    function deposit() {
        const amount = parseUnits(depositAmount || "0", CONFIG.usdcDecimals);
        writeContract({
            address: CONFIG.addresses.fundingVault,
            abi: vaultAbi,
            functionName: "deposit",
            args: [amount, address!],
        });
    }

    function requestWithdraw() {
        writeContract({
            address: CONFIG.addresses.fundingVault,
            abi: vaultAbi,
            functionName: "requestWithdraw",
            args: [shares ?? 0n],
        });
    }

    function processQueue() {
        writeContract({
            address: CONFIG.addresses.fundingVault,
            abi: vaultAbi,
            functionName: "processWithdrawQueue",
        });
    }

    function cancelRequest(index: bigint) {
        writeContract({
            address: CONFIG.addresses.fundingVault,
            abi: vaultAbi,
            functionName: "cancelWithdrawRequest",
            args: [index],
        });
    }

    const needsApproval = depositAmount !== "" && (allowance ?? 0n) < parseUnits(depositAmount, CONFIG.usdcDecimals);

    return (
        <div className="grid">
            <section className="card">
                <h2>Vault</h2>
                <Row label="NAV (totalAssets)" value={fmt(totalAssets)} />
                <Row label="Idle / free capital" value={fmt(freeCapital)} />
                <Row label="Deployed" value={fmt(totalDeployed)} />
                <Row label="First-loss reserve" value={fmt(firstLoss)} />
                <Row label="Attested reserves (PoR)" value={fmt(reserves)} />
                <Row label="Coverage" value={coverage !== undefined ? fmtBps(coverage) : "—"} />
            </section>

            <section className="card">
                <h2>Your Position</h2>
                <Row label="Shares" value={fmt(shares)} />
                <Row label="Max withdrawable now" value={fmt(maxWithdraw)} />
                <div className="row">
                    <input
                        placeholder="USDC amount"
                        value={depositAmount}
                        onChange={(e) => setDepositAmount(e.target.value)}
                    />
                    {needsApproval ? (
                        <button className="btn" onClick={approve} disabled={isPending || isMining}>
                            Approve
                        </button>
                    ) : (
                        <button className="btn primary" onClick={deposit} disabled={isPending || isMining || !address}>
                            Deposit
                        </button>
                    )}
                </div>
                <div className="row">
                    <button className="btn" onClick={requestWithdraw} disabled={isPending || isMining || !shares}>
                        Request Withdraw
                    </button>
                    <button className="btn" onClick={processQueue} disabled={isPending || isMining}>
                        Process Queue
                    </button>
                </div>
                <p className="muted">
                    Redemptions are queued and paid pro-rata as repayments free liquidity — an immediate redeem can
                    revert while capital is deployed.
                </p>
            </section>

            <section className="card">
                <h2>My Queue</h2>
                <ul className="list">
                    {myRequests.map((r) => (
                        <li key={r.index.toString()} className="row space">
                            <span>
                                #{r.index.toString()} — {fmt(r.result![2])} shares pending
                            </span>
                            <button
                                className="btn"
                                onClick={() => cancelRequest(r.index)}
                                disabled={isPending || isMining}
                            >
                                Cancel
                            </button>
                        </li>
                    ))}
                    {myRequests.length === 0 && <li className="muted">No pending requests.</li>}
                </ul>
                <p className="muted">
                    Cancelling recovers your un-filled shares; anything already paid out stays paid.
                </p>
            </section>

            <section className="card wide">
                <h2>Receivables</h2>
                <table>
                    <thead>
                        <tr>
                            <th>ID</th>
                            <th>Face value</th>
                            <th>Deployed</th>
                            <th>Maturity</th>
                            <th>Status</th>
                        </tr>
                    </thead>
                    <tbody>
                        {(assets ?? []).map((a) => (
                            <tr key={a.id}>
                                <td>{a.id}</td>
                                <td>{fmt(a.faceValue)}</td>
                                <td>{fmt(a.principalDeployed)}</td>
                                <td>{new Date(Number(a.maturity) * 1000).toLocaleDateString()}</td>
                                <td>
                                    <Status asset={a} />
                                </td>
                            </tr>
                        ))}
                        {(!assets || assets.length === 0) && (
                            <tr>
                                <td colSpan={5} className="muted">
                                    No indexed receivables yet.
                                </td>
                            </tr>
                        )}
                    </tbody>
                </table>
            </section>

            <section className="card">
                <h2>Redemption Queue</h2>
                <ul className="list">
                    {(queue ?? []).map((q, i) => (
                        <li key={i}>
                            {short(q.owner)} — {fmt(q.shares)} shares
                            {q.completed
                                ? " · done"
                                : q.cancelled
                                ? " · cancelled"
                                : q.fulfilledShares !== "0"
                                ? " · partial"
                                : ""}
                        </li>
                    ))}
                    {(!queue || queue.length === 0) && <li className="muted">Queue empty.</li>}
                </ul>
            </section>

            <section className="card">
                <h2>Vault Totals (indexed)</h2>
                <Row label="Deposited" value={fmt(vaultHistory?.totalDeposited)} />
                <Row label="Withdrawn" value={fmt(vaultHistory?.totalWithdrawn)} />
                <Row label="Principal repaid" value={fmt(vaultHistory?.totalRepaidPrincipal)} />
                <Row label="Yield" value={fmt(vaultHistory?.totalYield)} />
                <Row label="Fees" value={fmt(vaultHistory?.totalFees)} />
                <Row label="Defaults" value={fmt(vaultHistory?.totalDefaults)} />
                <Row label="Absorbed (first-loss)" value={fmt(vaultHistory?.totalAbsorbed)} />
            </section>
        </div>
    );
}

function Status({asset}: {asset: {matured: boolean; settled: boolean; defaulted: boolean}}) {
    if (asset.defaulted) return <span className="pill red">Defaulted</span>;
    if (asset.settled) return <span className="pill green">Settled</span>;
    if (asset.matured) return <span className="pill amber">Matured</span>;
    return <span className="pill">Active</span>;
}

function Row({label, value}: {label: string; value: string}) {
    return (
        <div className="row space">
            <span className="muted">{label}</span>
            <span>{value}</span>
        </div>
    );
}
