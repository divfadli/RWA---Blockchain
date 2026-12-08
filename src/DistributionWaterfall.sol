// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";

interface IFundingVault {
    function onRepayment(uint256 tokenId, uint256 principal, uint256 yieldAmount) external;
}

/**
 * @title DistributionWaterfall
 * @notice Applies incoming repayment through an explicit, ordered waterfall:
 *         servicing fee -> senior principal + interest (vault) -> residual originator.
 *
 * Single responsibility: split a repayment. It does NOT hold inventory of assets
 * or price risk.
 *
 * NOT audit-ready — MVP blueprint template.
 */
contract DistributionWaterfall is Ownable2Step, ReentrancyGuard {
    using SafeERC20 for IERC20;

    IERC20 public immutable settlementToken;
    IFundingVault public vault;

    /// @notice Servicing fee in basis points (1e4 = 100%).
    uint16 public servicingFeeBps;
    address public feeRecipient;

    /// @notice Authorized distributor (e.g. a CCIP receiver) allowed to call `distribute`.
    address public distributor;

    event RepaymentDistributed(
        uint256 indexed tokenId, uint256 fee, uint256 principal, uint256 yieldAmount, uint256 residual
    );
    event VaultUpdated(address indexed vault);
    event DistributorUpdated(address indexed distributor);

    modifier onlyOwnerOrDistributor() {
        require(msg.sender == owner() || msg.sender == distributor, "WATERFALL: not authorized");
        _;
    }

    constructor(address initialOwner, IERC20 settlementToken_, address feeRecipient_, uint16 servicingFeeBps_)
        Ownable(initialOwner)
    {
        require(address(settlementToken_) != address(0), "WATERFALL: zero token");
        require(feeRecipient_ != address(0), "WATERFALL: zero fee recipient");
        require(servicingFeeBps_ <= 1_000, "WATERFALL: fee too high"); // <= 10%
        settlementToken = settlementToken_;
        feeRecipient = feeRecipient_;
        servicingFeeBps = servicingFeeBps_;
    }

    /// @notice Distribute a repayment already transferred into this contract.
    /// @param tokenId   the receivable being repaid
    /// @param principal senior principal to return to the vault
    /// @param yieldAmount interest due to the vault
    /// @param gross     total tokens held for this repayment (fee + principal + yield + residual)
    function distribute(uint256 tokenId, uint256 principal, uint256 yieldAmount, uint256 gross)
        external
        nonReentrant
        onlyOwnerOrDistributor
    {
        require(gross > 0, "WATERFALL: zero gross");

        uint256 fee = (gross * servicingFeeBps) / 10_000;
        uint256 owedToVault = principal + yieldAmount;
        require(gross >= fee + owedToVault, "WATERFALL: gross too low");
        uint256 residual = gross - fee - owedToVault;

        if (fee > 0) {
            settlementToken.safeTransfer(feeRecipient, fee);
        }
        if (owedToVault > 0) {
            settlementToken.safeTransfer(address(vault), owedToVault);
            vault.onRepayment(tokenId, principal, yieldAmount);
        }
        if (residual > 0) {
            // Residual returns to the originator (SME); wired to owner for the MVP.
            settlementToken.safeTransfer(owner(), residual);
        }

        // Reports the split that was actually paid, so it must follow the transfers and
        // the vault callback.
        // forge-lint: disable-next-line(reentrancy-events)
        emit RepaymentDistributed(tokenId, fee, principal, yieldAmount, residual);
    }

    function setVault(address vault_) external onlyOwner {
        require(vault_ != address(0), "WATERFALL: zero vault");
        vault = IFundingVault(vault_);
        emit VaultUpdated(vault_);
    }

    function setServicingFee(uint16 servicingFeeBps_) external onlyOwner {
        require(servicingFeeBps_ <= 1_000, "WATERFALL: fee too high");
        servicingFeeBps = servicingFeeBps_;
    }

    /// @notice Set the authorized distributor (e.g. the CCIP repayment receiver).
    /// @dev A zero distributor is rejected; use `setDistributor(address(this))` only if you
    ///      deliberately want the owner path alone to drive settlement.
    function setDistributor(address distributor_) external onlyOwner {
        require(distributor_ != address(0), "WATERFALL: zero distributor");
        distributor = distributor_;
        emit DistributorUpdated(distributor_);
    }
}
