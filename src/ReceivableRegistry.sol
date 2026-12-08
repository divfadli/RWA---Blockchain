// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {IChainlinkAttestor} from "./interfaces/IChainlinkAttestor.sol";

/**
 * @title ReceivableRegistry
 * @notice Mints a real-world receivable (e.g. an invoice) as an ERC-721 token,
 *         gated by a Chainlink Functions attestation.
 *
 * Single responsibility: mint + track the lifecycle of one asset per tokenId.
 * It does NOT hold funds, price risk, or distribute proceeds.
 *
 * NOT audit-ready — MVP blueprint template.
 */
contract ReceivableRegistry is ERC721, Ownable2Step {
    struct Asset {
        bytes32 assetId; // hash of the offchain legal document
        string metadataURI; // IPFS pointer to the invoice / PoD bundle
        uint256 faceValue; // face value in settlement-token decimals
        uint64 maturity; // unix timestamp
        address originator; // SME / exporter
        bool matured; // true once a keeper flags it past maturity
        bool settled; // true once repaid
        bool defaulted; // true if written off
    }

    IChainlinkAttestor public attestor;
    /// @notice Authorized automation caller (Chainlink Automation keeper) that may
    ///         flag assets past maturity. Owner is always authorized.
    address public keeper;
    uint256 public nextAssetId = 1;
    mapping(uint256 => Asset) public assets;

    event AssetMinted(uint256 indexed tokenId, bytes32 indexed assetId, uint256 faceValue, uint64 maturity);
    event AssetMatured(uint256 indexed tokenId);
    event AssetSettled(uint256 indexed tokenId);
    event AssetDefaulted(uint256 indexed tokenId);
    event AttestorUpdated(address indexed attestor);
    event KeeperUpdated(address indexed keeper);

    modifier onlyOwnerOrKeeper() {
        require(msg.sender == owner() || msg.sender == keeper, "REGISTRY: not authorized");
        _;
    }

    constructor(address initialOwner, address attestor_) ERC721("RWA Receivable", "RWARCV") Ownable(initialOwner) {
        attestor = IChainlinkAttestor(attestor_);
    }

    /// @notice Mint an asset token only if the oracle attests the document.
    /// @dev Compliance lives in the token layer; minting here is owner-gated (originator onboarding).
    function mintReceivable(
        address to,
        bytes32 assetId,
        string calldata metadataURI,
        uint256 faceValue,
        uint64 maturity
    ) external onlyOwner returns (uint256 tokenId) {
        require(to != address(0), "REGISTRY: bad recipient");
        require(assetId != bytes32(0), "REGISTRY: bad assetId");

        (bool valid, uint256 attestedValue, uint64 attestedMaturity) = attestor.attestation(assetId);

        require(valid, "REGISTRY: unverified asset");
        require(attestedValue == faceValue, "REGISTRY: value mismatch");
        require(attestedMaturity == maturity, "REGISTRY: maturity mismatch");
        // Maturity is a policy deadline, not a value-bearing quantity.
        // forge-lint: disable-next-line(block-timestamp)
        require(maturity > block.timestamp, "REGISTRY: already matured");

        tokenId = nextAssetId++;
        assets[tokenId] = Asset({
            assetId: assetId,
            metadataURI: metadataURI,
            faceValue: faceValue,
            maturity: maturity,
            originator: to,
            matured: false,
            settled: false,
            defaulted: false
        });

        // State + event before the external _safeMint so consumers can rely on logs.
        emit AssetMinted(tokenId, assetId, faceValue, maturity);
        _safeMint(to, tokenId);
    }

    // ---- Lifecycle hooks, called by the settlement / servicing / automation layer ----

    /// @notice Flag an asset as past maturity. Callable by the owner or the automation
    ///         keeper once block.timestamp has reached the asset's maturity.
    function markMatured(uint256 tokenId) external onlyOwnerOrKeeper {
        _requireOwned(tokenId);
        Asset storage a = assets[tokenId];
        require(!a.matured, "REGISTRY: already matured");
        // forge-lint: disable-next-line(block-timestamp)
        require(block.timestamp >= a.maturity, "REGISTRY: not yet matured");
        a.matured = true;
        emit AssetMatured(tokenId);
    }

    function markSettled(uint256 tokenId) external onlyOwner {
        _requireOwned(tokenId);
        assets[tokenId].settled = true;
        emit AssetSettled(tokenId);
    }

    function markDefaulted(uint256 tokenId) external onlyOwner {
        _requireOwned(tokenId);
        assets[tokenId].defaulted = true;
        emit AssetDefaulted(tokenId);
    }

    /// @notice true when an asset is past maturity and still needs the maturity
    ///         transition (not already matured, settled, or defaulted). The keeper
    ///         uses this to build its work list.
    function needsSettlement(uint256 tokenId) external view returns (bool) {
        if (tokenId == 0 || tokenId >= nextAssetId) return false;
        Asset memory a = assets[tokenId];
        if (a.matured || a.settled || a.defaulted) return false;
        // forge-lint: disable-next-line(block-timestamp)
        return block.timestamp >= a.maturity;
    }

    /// @notice Set the automation keeper (Chainlink Automation forwarder).
    /// @dev A zero keeper silently disables automation, so it is rejected; rotate the
    ///      keeper (including off) via governance instead.
    function setKeeper(address keeper_) external onlyOwner {
        require(keeper_ != address(0), "REGISTRY: zero keeper");
        keeper = keeper_;
        emit KeeperUpdated(keeper_);
    }

    /// @notice Total number of assets ever minted (ids are 1..nextAssetId-1).
    function assetCount() external view returns (uint256) {
        return nextAssetId - 1;
    }

    function tokenURI(uint256 tokenId) public view override returns (string memory) {
        _requireOwned(tokenId);
        return assets[tokenId].metadataURI;
    }

    function setAttestor(address attestor_) external onlyOwner {
        require(attestor_ != address(0), "REGISTRY: zero attestor");
        attestor = IChainlinkAttestor(attestor_);
        emit AttestorUpdated(attestor_);
    }
}
