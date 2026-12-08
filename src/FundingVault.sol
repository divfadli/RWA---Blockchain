// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC4626} from "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {IReserveOracle} from "./interfaces/IReserveOracle.sol";

/**
 * @title FundingVault
 * @notice ERC-4626 stablecoin funding vault that deploys capital into attested
 *         receivables and receives waterfall proceeds back as yield.
 *
 * Single responsibility: pool investor capital, track deployed vs free capital,
 * and reflect repayment into NAV. It does NOT price receivables or run compliance.
 *
 * NAV accounting: `totalAssets()` = idle balance + outstanding deployed capital.
 * Capital that leaves the vault is still an asset of the fund, so overriding
 * totalAssets() keeps the ERC-4626 share price correct while capital is deployed.
 * Liquidity: an immediate redeem larger than the idle balance reverts; use
 * requestWithdraw() to escrow shares in the FIFO queue, which auto-processes as
 * repayments free up stablecoin (and can be poked with processWithdrawQueue()).
 *
 * In production the shares are wrapped in an ERC-3643 permissioned token so only
 * KYC'd, eligible investors can hold them.
 *
 * NOT audit-ready — MVP blueprint template.
 */
contract FundingVault is ERC4626, Ownable2Step {
    using SafeERC20 for IERC20;

    /// @notice Receivables this vault has funded (tokenId of the registry NFT).
    uint256[] public fundedAssets;
    /// @notice True once an asset has been added to fundedAssets.
    mapping(uint256 => bool) public isFunded;
    /// @notice Outstanding capital deployed per asset.
    mapping(uint256 => uint256) public deployedCapital;
    /// @notice Authorized settlement caller (the DistributionWaterfall).
    address public settlement;

    /// @notice A queued redemption request (shares escrowed in the vault).
    struct WithdrawRequest {
        address owner;
        uint256 shares; // original requested shares
        uint256 remaining; // shares not yet paid out (partial-fill support)
        bool cancelled; // true once the owner withdraws the request
    }

    /// @notice FIFO queue of redemption requests awaiting idle liquidity.
    WithdrawRequest[] public withdrawQueue;
    /// @notice Index of the next request to process.
    uint256 public queueHead;
    /// @notice Total shares currently escrowed across the queue.
    uint256 public totalQueuedShares;
    /// @notice Maximum number of pending requests allowed (bounds processing gas).
    uint256 public maxQueueLength = 500;

    /// @notice Optional Proof-of-Reserve feed. When set, the vault refuses to lend
    ///         beyond attested reserves (a real-world risk control).
    IReserveOracle public reserveOracle;

    /// @notice First-loss buffer: settlement tokens set aside to absorb defaults before
    ///         they reach senior share holders. Excluded from NAV and from deployable capital.
    uint256 public firstLossReserve;

    event CapitalDeployed(uint256 indexed tokenId, address indexed to, uint256 amount);
    event RepaymentReceived(uint256 indexed tokenId, uint256 principal, uint256 yieldAmount);
    event DefaultRecorded(uint256 indexed tokenId, uint256 loss, uint256 absorbed);
    event FirstLossFunded(address indexed from, uint256 amount);
    event FirstLossWithdrawn(address indexed to, uint256 amount);
    event SettlementUpdated(address indexed settlement);
    event ReserveOracleUpdated(address indexed reserveOracle);
    event WithdrawRequested(address indexed owner, uint256 index, uint256 shares);
    event WithdrawFulfilled(address indexed owner, uint256 index, uint256 shares, uint256 assets);
    event WithdrawRequestCancelled(address indexed owner, uint256 index, uint256 shares);
    event MaxQueueLengthUpdated(uint256 maxQueueLength);
    event QueueHeadAdvanced(uint256 head);

    modifier onlyOwnerOrSettlement() {
        require(msg.sender == owner() || msg.sender == settlement, "VAULT: not authorized");
        _;
    }

    constructor(IERC20 asset_, address initialOwner)
        ERC4626(asset_)
        ERC20("RWA Senior Vault Share", "vRWA")
        Ownable(initialOwner)
    {
        require(initialOwner != address(0), "VAULT: zero owner");
    }

    /// @notice NAV for share holders = deployable idle balance + outstanding deployed
    ///         capital. The first-loss reserve is excluded (it belongs to no share holder).
    function totalAssets() public view override returns (uint256) {
        return _idleExcludingReserve() + totalDeployed();
    }

    /// @notice Stablecoin not currently deployed and not earmarked as first-loss
    ///         (immediately withdrawable / deployable).
    function freeCapital() public view returns (uint256) {
        return _idleExcludingReserve();
    }

    function _idleExcludingReserve() internal view returns (uint256) {
        // forge-lint: disable-next-line(calls-loop)
        uint256 bal = IERC20(asset()).balanceOf(address(this));
        return bal > firstLossReserve ? bal - firstLossReserve : 0;
    }

    // ---- ERC-4626 view conformance ----
    //
    // While capital is deployed, only the idle balance can leave immediately. The
    // inherited `maxWithdraw`/`maxRedeem` report the full balance-based amount, which
    // would overstate what actually works (an immediate redeem beyond idle reverts).
    // Override both to the immediately-withdrawable amount so integrators are not misled.

    /// @inheritdoc ERC4626
    function maxWithdraw(address owner) public view override returns (uint256) {
        uint256 assets = convertToAssets(balanceOf(owner));
        uint256 idle = _idleExcludingReserve();
        return assets < idle ? assets : idle;
    }

    /// @inheritdoc ERC4626
    function maxRedeem(address owner) public view override returns (uint256) {
        uint256 idle = _idleExcludingReserve();
        uint256 redeemable = convertToShares(idle);
        uint256 shares = balanceOf(owner);
        return redeemable < shares ? redeemable : shares;
    }

    /// @notice Deploy deposited stablecoin into a specific attested receivable.
    /// @dev When a reserve oracle is set, the total deployed capital may never exceed
    ///      the attested, fresh reserve value (proof-of-reserve risk control).
    function deployCapital(uint256 tokenId, address to, uint256 amount) external onlyOwner {
        require(to != address(0), "VAULT: bad recipient");
        require(amount > 0, "VAULT: zero amount");
        require(amount <= freeCapital(), "VAULT: insufficient free capital");

        if (address(reserveOracle) != address(0)) {
            uint256 newTotal = totalDeployed() + amount;
            require(reserveOracle.isFullyBacked(newTotal), "VAULT: exceeds attested reserves");
        }

        if (!isFunded[tokenId]) {
            isFunded[tokenId] = true;
            fundedAssets.push(tokenId);
        }
        deployedCapital[tokenId] += amount;

        IERC20(asset()).safeTransfer(to, amount);
        emit CapitalDeployed(tokenId, to, amount);
    }

    /// @notice Set or clear the Proof-of-Reserve oracle. Zero clears the check.
    function setReserveOracle(address reserveOracle_) external onlyOwner {
        reserveOracle = IReserveOracle(reserveOracle_);
        emit ReserveOracleUpdated(reserveOracle_);
    }

    /// @notice Record repayment; principal restores NAV, yield accrues to shares.
    /// @dev Originated by the DistributionWaterfall after it has transferred the
    ///      principal + yield into this vault. Callable by owner or the settlement role.
    function onRepayment(uint256 tokenId, uint256 principal, uint256 yieldAmount) external onlyOwnerOrSettlement {
        require(deployedCapital[tokenId] >= principal, "VAULT: principal exceeds deployed");
        deployedCapital[tokenId] -= principal;
        emit RepaymentReceived(tokenId, principal, yieldAmount);

        // Newly freed liquidity may satisfy queued redemptions.
        if (queueHead < withdrawQueue.length) {
            processWithdrawQueue();
        }
    }

    function setSettlement(address settlement_) external onlyOwner {
        require(settlement_ != address(0), "VAULT: zero settlement");
        settlement = settlement_;
        emit SettlementUpdated(settlement_);
    }

    /// @notice Record a default and write off the outstanding principal.
    /// @dev The first-loss reserve absorbs as much of the loss as it can; only the
    ///      remainder socializes to senior share holders (NAV falls). Callable by owner
    ///      or the settlement role (after a default is attested).
    function recordDefault(uint256 tokenId) external onlyOwnerOrSettlement {
        uint256 loss = deployedCapital[tokenId];
        require(loss > 0, "VAULT: nothing deployed");
        deployedCapital[tokenId] = 0;

        uint256 absorbed = loss < firstLossReserve ? loss : firstLossReserve;
        firstLossReserve -= absorbed;

        emit DefaultRecorded(tokenId, loss, absorbed);
    }

    /// @notice Fund the first-loss reserve. The caller transfers `amount` settlement
    ///         tokens to the vault; the amount is earmarked (excluded from NAV).
    function fundFirstLoss(uint256 amount) external {
        require(amount > 0, "VAULT: zero amount");
        IERC20(asset()).safeTransferFrom(msg.sender, address(this), amount);
        firstLossReserve += amount;
        emit FirstLossFunded(msg.sender, amount);
    }

    /// @notice Withdraw un-deployed first-loss reserve (owner). Cannot withdraw reserve
    ///         that is not actually held as idle balance.
    function withdrawFirstLoss(address to, uint256 amount) external onlyOwner {
        require(to != address(0), "VAULT: bad recipient");
        require(amount > 0 && amount <= firstLossReserve, "VAULT: exceeds reserve");
        require(amount <= IERC20(asset()).balanceOf(address(this)), "VAULT: reserve deployed");
        firstLossReserve -= amount;
        IERC20(asset()).safeTransfer(to, amount);
        emit FirstLossWithdrawn(to, amount);
    }

    function totalDeployed() public view returns (uint256 sum) {
        for (uint256 i = 0; i < fundedAssets.length; i++) {
            sum += deployedCapital[fundedAssets[i]];
        }
    }

    function fundedAssetsLength() external view returns (uint256) {
        return fundedAssets.length;
    }

    // ---- Redemption queue (handles the "capital is deployed" liquidity gap) ----
    //
    // While capital is lent out, an immediate redeem may exceed idle liquidity. The
    // queue lets an investor escrow shares now and receive assets once a repayment
    // (or maturation) frees up stablecoin.
    //
    // Fairness: idle liquidity released each round is distributed **pro-rata by
    // remaining shares** across all pending requests, so a large early request cannot
    // starve later ones. Requests that reach zero are skipped and the head advances.

    /// @notice Number of requests still awaiting processing (including the head).
    function queueLength() external view returns (uint256) {
        return withdrawQueue.length - queueHead;
    }

    /// @notice Escrow shares to redeem once idle liquidity is available.
    function requestWithdraw(uint256 shares) external {
        require(shares > 0, "VAULT: zero shares");
        require(withdrawQueue.length - queueHead < maxQueueLength, "VAULT: queue full");
        _transfer(msg.sender, address(this), shares);
        totalQueuedShares += shares;
        withdrawQueue.push(WithdrawRequest({owner: msg.sender, shares: shares, remaining: shares, cancelled: false}));
        emit WithdrawRequested(msg.sender, withdrawQueue.length - 1, shares);
    }

    /// @notice Cancel a still-pending redemption request and recover the escrowed shares.
    /// @dev Only un-filled shares can be recovered; anything already paid out stays paid.
    ///      The request is marked cancelled so the processor skips it and the head can advance.
    function cancelWithdrawRequest(uint256 index) external {
        require(index >= queueHead && index < withdrawQueue.length, "VAULT: bad index");
        WithdrawRequest storage req = withdrawQueue[index];
        require(req.owner == msg.sender, "VAULT: not owner");
        require(!req.cancelled, "VAULT: already cancelled");

        uint256 recoverable = req.remaining;
        req.cancelled = true;
        req.remaining = 0;
        totalQueuedShares -= recoverable;

        if (recoverable > 0) {
            _transfer(address(this), msg.sender, recoverable);
        }
        emit WithdrawRequestCancelled(msg.sender, index, recoverable);

        // If the head was cancelled it is no longer "remaining" -> advance the head.
        if (index == queueHead) {
            _advanceHead();
        }
    }

    function _advanceHead() internal {
        uint256 head = queueHead;
        uint256 len = withdrawQueue.length;
        while (head < len && withdrawQueue[head].remaining == 0) {
            head++;
        }
        if (head != queueHead) {
            queueHead = head;
            emit QueueHeadAdvanced(head);
        }
    }

    /// @notice Cap the number of pending requests to bound processing gas (owner).
    function setMaxQueueLength(uint256 maxQueueLength_) external onlyOwner {
        require(maxQueueLength_ > 0, "VAULT: zero cap");
        maxQueueLength = maxQueueLength_;
        emit MaxQueueLengthUpdated(maxQueueLength_);
    }

    /// @notice Process queued redemptions, splitting available idle liquidity
    ///         pro-rata across pending requests. Anyone may call this.
    /// @return processed number of fills performed (including partial fills)
    function processWithdrawQueue() public returns (uint256 processed) {
        uint256 head = queueHead;
        uint256 len = withdrawQueue.length;
        if (head >= len) return 0;

        uint256 free = freeCapital();
        if (free == 0) return 0;

        // Total shares still pending -> pro-rata denominator.
        uint256 totalRemaining = 0;
        for (uint256 i = head; i < len; i++) {
            totalRemaining += withdrawQueue[i].remaining;
        }
        if (totalRemaining == 0) return 0;

        uint256 remainingFree = free;
        for (uint256 i = head; i < len; i++) {
            WithdrawRequest storage req = withdrawQueue[i];
            if (req.remaining == 0 || req.cancelled) continue;

            uint256 allocation = (free * req.remaining) / totalRemaining;
            if (allocation > remainingFree) allocation = remainingFree;
            if (allocation == 0) continue;

            uint256 sharesToFill = convertToShares(allocation);
            if (sharesToFill > req.remaining) sharesToFill = req.remaining;

            uint256 assets = previewRedeem(sharesToFill);
            // Rounding guard: never pay more than this request's allocation.
            while (sharesToFill > 0 && assets > allocation) {
                sharesToFill -= 1;
                assets = previewRedeem(sharesToFill);
            }
            if (sharesToFill == 0) continue;

            req.remaining -= sharesToFill;
            remainingFree -= assets;
            totalQueuedShares -= sharesToFill;
            _burn(address(this), sharesToFill);
            IERC20(asset()).safeTransfer(req.owner, assets);
            emit WithdrawFulfilled(req.owner, i, sharesToFill, assets);
            processed++;
        }

        // Advance the head past requests that are now fully filled or cancelled.
        _advanceHead();
    }

    function withdrawQueueTail() external view returns (uint256) {
        return withdrawQueue.length;
    }

    function requestAt(uint256 index)
        external
        view
        returns (address owner, uint256 shares, uint256 remaining, bool cancelled)
    {
        WithdrawRequest memory r = withdrawQueue[index];
        return (r.owner, r.shares, r.remaining, r.cancelled);
    }

    /// @notice Remaining (unfilled) shares of the current head request.
    function headRemaining() external view returns (uint256) {
        if (queueHead >= withdrawQueue.length) return 0;
        return withdrawQueue[queueHead].remaining;
    }
}
