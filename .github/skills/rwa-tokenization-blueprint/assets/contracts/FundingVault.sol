// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/**
 * @title FundingVault
 * @notice Reference skeleton for an ERC-4626 stablecoin funding vault that
 *         deploys capital into attested receivables and receives waterfall
 *         proceeds back as yield.
 *
 * MVP/blueprint template — NOT audit-ready. In production, wrap shares in an
 * ERC-3643 permissioned token so only KYC'd, eligible investors can hold them.
 */
import {ERC4626} from "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

contract FundingVault is ERC4626, Ownable {
    using SafeERC20 for IERC20;

    /// @notice Receivables this vault has funded (tokenId of the registry NFT).
    uint256[] public fundedAssets;
    /// @notice True once an asset has been added to fundedAssets.
    mapping(uint256 => bool) public isFunded;
    /// @notice Capital deployed per asset.
    mapping(uint256 => uint256) public deployedCapital;
    /// @notice Authorized settlement caller (the DistributionWaterfall).
    address public settlement;

    event CapitalDeployed(uint256 indexed tokenId, address indexed to, uint256 amount);
    event RepaymentReceived(uint256 indexed tokenId, uint256 principal, uint256 yieldAmount);

    modifier onlyOwnerOrSettlement() {
        require(msg.sender == owner() || msg.sender == settlement, "VAULT: not authorized");
        _;
    }

    constructor(IERC20 asset_, address initialOwner)
        ERC4626(asset_)
        ERC20("RWA Senior Vault Share", "vRWA")
        Ownable(initialOwner)
    {}

    /// @notice NAV = idle balance + outstanding deployed capital. Capital that has
    ///         left the vault is still an asset of the fund, so overriding this is
    ///         what keeps the ERC-4626 share price correct while capital is deployed.
    function totalAssets() public view override returns (uint256) {
        return IERC20(asset()).balanceOf(address(this)) + totalDeployed();
    }

    /// @notice Stablecoin not currently deployed (immediately withdrawable).
    function freeCapital() public view returns (uint256) {
        return IERC20(asset()).balanceOf(address(this));
    }

    /// @notice Deploy deposited stablecoin into a specific attested receivable.
    function deployCapital(uint256 tokenId, address to, uint256 amount) external onlyOwner {
        require(to != address(0), "VAULT: bad recipient");
        require(amount > 0, "VAULT: zero amount");
        require(amount <= freeCapital(), "VAULT: insufficient free capital");

        if (!isFunded[tokenId]) {
            isFunded[tokenId] = true;
            fundedAssets.push(tokenId);
        }
        deployedCapital[tokenId] += amount;

        IERC20(asset()).safeTransfer(to, amount);
        emit CapitalDeployed(tokenId, to, amount);
    }

    /// @notice Record repayment; principal restores NAV, yield accrues to shares.
    /// @dev Originates from the DistributionWaterfall after it has transferred the
    ///      principal + yield into this vault.
    function onRepayment(uint256 tokenId, uint256 principal, uint256 yieldAmount)
        external
        onlyOwnerOrSettlement
    {
        require(deployedCapital[tokenId] >= principal, "VAULT: principal exceeds deployed");
        deployedCapital[tokenId] -= principal;
        emit RepaymentReceived(tokenId, principal, yieldAmount);
        // principal + yieldAmount were already transferred in by the waterfall
    }

    function setSettlement(address settlement_) external onlyOwner {
        require(settlement_ != address(0), "VAULT: zero settlement");
        settlement = settlement_;
    }

    function totalDeployed() public view returns (uint256 sum) {
        for (uint256 i = 0; i < fundedAssets.length; i++) {
            sum += deployedCapital[fundedAssets[i]];
        }
    }
}
