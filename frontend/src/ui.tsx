import {useAccount, useConnect, useDisconnect} from "wagmi";
import {CONFIG} from "./config";

export function short(addr?: string): string {
    if (!addr) return "";
    return `${addr.slice(0, 6)}…${addr.slice(-4)}`;
}

/** Format a token amount given decimals, with thousands separators. */
export function fmt(raw: string | bigint | null | undefined, decimals = CONFIG.usdcDecimals): string {
    if (raw === null || raw === undefined) return "—";
    const v = BigInt(raw);
    const base = 10n ** BigInt(decimals);
    const whole = v / base;
    const frac = v % base;
    const fracStr = frac.toString().padStart(decimals, "0").replace(/0+$/, "");
    const wholeStr = whole.toLocaleString("en-US");
    return fracStr ? `${wholeStr}.${fracStr}` : wholeStr;
}

export function fmtBps(bps: bigint | string | null | undefined): string {
    if (bps === null || bps === undefined) return "—";
    return `${(Number(bps) / 100).toFixed(2)}%`;
}

export function ConnectButton() {
    const {address, isConnected} = useAccount();
    const {connect, connectors} = useConnect();
    const {disconnect} = useDisconnect();

    if (isConnected) {
        return (
            <button className="btn" onClick={() => disconnect()}>
                {short(address)} · Disconnect
            </button>
        );
    }
    return (
        <button className="btn primary" onClick={() => connect({connector: connectors[0]})}>
            Connect Wallet
        </button>
    );
}
