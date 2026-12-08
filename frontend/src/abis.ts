import {parseAbi} from "viem";

// Typed ABIs (viem `parseAbi`) — kept in-sync with the contracts under ../src.

export const vaultAbi = parseAbi([
    "function asset() view returns (address)",
    "function totalAssets() view returns (uint256)",
    "function freeCapital() view returns (uint256)",
    "function totalDeployed() view returns (uint256)",
    "function firstLossReserve() view returns (uint256)",
    "function settlement() view returns (address)",
    "function reserveOracle() view returns (address)",
    "function balanceOf(address) view returns (uint256)",
    "function convertToAssets(uint256 shares) view returns (uint256)",
    "function previewRedeem(uint256 shares) view returns (uint256)",
    "function maxWithdraw(address owner) view returns (uint256)",
    "function maxRedeem(address owner) view returns (uint256)",
    "function deposit(uint256 assets, address receiver) returns (uint256)",
    "function redeem(uint256 shares, address receiver, address owner) returns (uint256)",
    "function requestWithdraw(uint256 shares)",
    "function cancelWithdrawRequest(uint256 index)",
    "function processWithdrawQueue() returns (uint256)",
    "function queueLength() view returns (uint256)",
    "function queueHead() view returns (uint256)",
    "function withdrawQueueTail() view returns (uint256)",
    "function requestAt(uint256 index) view returns (address owner, uint256 shares, uint256 remaining, bool cancelled)",
]);

export const tokenAbi = parseAbi([
    "function name() view returns (string)",
    "function symbol() view returns (string)",
    "function totalSupply() view returns (uint256)",
    "function balanceOf(address) view returns (uint256)",
    "function frozen(address) view returns (bool)",
    "function agents(address) view returns (bool)",
    "function identityRegistry() view returns (address)",
    "function compliance() view returns (address)",
    "function reserveOracle() view returns (address)",
    "function canTransfer(address from, address to, uint256 amount) view returns (bool)",
]);

export const registryAbi = parseAbi([
    "function assetCount() view returns (uint256)",
    "function nextAssetId() view returns (uint256)",
    "function keeper() view returns (address)",
    "function assets(uint256) view returns (bytes32 assetId, string metadataURI, uint256 faceValue, uint64 maturity, address originator, bool matured, bool settled, bool defaulted)",
]);

export const porAbi = parseAbi([
    "function reserves() view returns (uint256)",
    "function isFresh() view returns (bool)",
    "function isFullyBacked(uint256 outstanding) view returns (bool)",
    "function coverageBps(uint256 outstanding) view returns (uint256)",
    "function maxAge() view returns (uint256)",
]);

export const erc20Abi = parseAbi([
    "function approve(address spender, uint256 amount) returns (bool)",
    "function allowance(address owner, address spender) view returns (uint256)",
    "function balanceOf(address) view returns (uint256)",
    "function decimals() view returns (uint8)",
]);
