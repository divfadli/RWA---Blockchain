// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/**
 * @title ReceivableRegistry
 * @notice Reference skeleton for minting a real-world asset (e.g. an invoice /
 *         receivable) as an ERC-721 token, gated by an oracle attestation.
 *
 * MVP/blueprint template — NOT audit-ready. Wire to OpenZeppelin ERC721 and an
 * ERC-3643-compatible compliance layer before any production use.
 */
import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

interface IChainlinkAttestor {
    /// @return valid  true when the offchain document/invoice is verified
    function isVerified(bytes32 assetId) external view returns (bool valid);

    /// @return valid     true when verified
    /// @return faceValue face value in settlement-token decimals
    /// @return maturity  unix timestamp of maturity
    function attestation(bytes32 assetId) external view returns (bool valid, uint256 faceValue, uint64 maturity);
}

contract ReceivableRegistry is ERC721, Ownable {
    struct Asset {
        bytes32 assetId;        // hash of the offchain legal document
        string metadataURI;     // IPFS pointer to the invoice / PoD bundle
        uint256 faceValue;      // face value in stablecoin decimals
        uint64 maturity;        // unix timestamp
        address originator;     // SME / exporter
        bool matured;           // true once a keeper flags it past maturity
        bool settled;           // true once repaid
        bool defaulted;         // true if written off
    }

    IChainlinkAttestor public attestor;
    /// @notice Authorized automation caller (Chainlink Automation keeper).
    address public keeper;
    uint256 public nextAssetId = 1;
    mapping(uint256 => Asset) public assets;

    event AssetMinted(uint256 indexed tokenId, bytes32 indexed assetId, uint256 faceValue, uint64 maturity);
    event AssetMatured(uint256 indexed tokenId);
    event AssetSettled(uint256 indexed tokenId);
    event AssetDefaulted(uint256 indexed tokenId);
    event KeeperUpdated(address indexed keeper);

    modifier onlyOwnerOrKeeper() {
        require(msg.sender == owner() || msg.sender == keeper, "REGISTRY: not authorized");
        _;
    }

    constructor(address initialOwner, address attestor_)
        ERC721("RWA Receivable", "RWARCV")
        Ownable(initialOwner)
    {
        attestor = IChainlinkAttestor(attestor_);
    }

    /// @notice Mint a compliant asset token only if the oracle attests the document.
    function mintReceivable(
        address to,
        bytes32 assetId,
        string calldata metadataURI,
        uint256 faceValue,
        uint64 maturity
    ) external onlyOwner returns (uint256 tokenId) {
        (bool valid, uint256 attestedValue, uint64 attestedMaturity) = attestor.attestation(assetId);

        require(valid, "REGISTRY: unverified asset");
        require(attestedValue == faceValue, "REGISTRY: value mismatch");
        require(attestedMaturity == maturity, "REGISTRY: maturity mismatch");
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

    // ---- Lifecycle hooks, called by settlement / servicing / automation ----

    /// @notice Flag an asset past maturity. Owner or the Chainlink Automation keeper.
    function markMatured(uint256 tokenId) external onlyOwnerOrKeeper {
        _requireOwned(tokenId);
        Asset storage a = assets[tokenId];
        require(!a.matured, "REGISTRY: already matured");
        require(block.timestamp >= a.maturity, "REGISTRY: not yet matured");
        a.matured = true;
        emit AssetMatured(tokenId);
    }

    /// @notice true when an asset is past maturity and still needs the transition.
    /// @dev MUST return false once already matured/settled/defaulted, or the keeper
    ///      re-marks and reverts. This is the predicate `checkUpkeep` loops over.
    function needsSettlement(uint256 tokenId) external view returns (bool) {
        if (tokenId == 0 || tokenId >= nextAssetId) return false;
        Asset memory a = assets[tokenId];
        if (a.matured || a.settled || a.defaulted) return false;
        return block.timestamp >= a.maturity;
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

    /// @notice Total number of assets ever minted (ids are 1..assetCount).
    function assetCount() external view returns (uint256) {
        return nextAssetId - 1;
    }

    function setKeeper(address keeper_) external onlyOwner {
        keeper = keeper_;
        emit KeeperUpdated(keeper_);
    }

    function tokenURI(uint256 tokenId) public view override returns (string memory) {
        _requireOwned(tokenId);
        return assets[tokenId].metadataURI;
    }

    function setAttestor(address attestor_) external onlyOwner {
        attestor = IChainlinkAttestor(attestor_);
    }
}
