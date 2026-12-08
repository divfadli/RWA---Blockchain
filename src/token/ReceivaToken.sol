// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {IIdentityRegistry} from "../interfaces/IIdentityRegistry.sol";
import {ICompliance} from "../interfaces/ICompliance.sol";
import {IReserveOracle} from "../interfaces/IReserveOracle.sol";
import {IERC165} from "../interfaces/IERC165.sol";

/**
 * @title ReceivaToken
 * @notice Permissioned security token (ERC-3643 / T-REX style) representing a
 *         participation interest in a receivable pool. Every transfer is gated by
 *         the bound IdentityRegistry (ONCHAINID claims) and ModularCompliance.
 *
 * Compliance is enforced in the token layer: a wallet that fails identity or any
 * compliance module cannot receive or send the token — no offchain allowlist.
 *
 * Single responsibility: enforce eligibility and move balances. It does NOT
 * price, mint policy, or hold funds beyond balances.
 *
 * MVP subset of ERC-3643: transfers, agent mint/burn, freeze, forced transfer,
 * identity + compliance binding. The full T-REX standard adds recovery, partition
 * and richer agent roles — use the Tokeny suite for production.
 *
 * NOT audit-ready — MVP blueprint template.
 */
contract ReceivaToken is ERC20, Ownable2Step, IERC165 {
    /// @dev ERC-165 interface id advertised for ERC-3643-style permissioned tokens.
    ///      The canonical T-REX id should be taken from the Tokeny suite; this local
    ///      id is stable for our own integrators and tooling.
    bytes4 private constant ERC3643_TOKEN_INTERFACE_ID = 0x9d2f9d0b;

    IIdentityRegistry public identityRegistry;
    ICompliance public compliance;

    /// @notice Optional Proof-of-Reserve feed. When set, minting cannot exceed the
    ///         value of freshly attested offchain reserves.
    IReserveOracle public reserveOracle;

    mapping(address => bool) public agents;
    /// @notice Full wallet freeze (all balance untransferable).
    mapping(address => bool) public frozen;
    /// @notice Partial freeze: amount of a wallet's balance that cannot move.
    mapping(address => uint256) public frozenTokens;

    event AgentAdded(address indexed agent);
    event AgentRemoved(address indexed agent);
    event Frozen(address indexed wallet, bool frozen);
    event TokensFrozen(address indexed wallet, uint256 amount);
    event TokensUnfrozen(address indexed wallet, uint256 amount);
    event RecoverySuccess(address indexed lostWallet, address indexed newWallet, address indexed investorOnchainID);
    event IdentityRegistryUpdated(address indexed registry);
    event ComplianceUpdated(address indexed compliance);
    event ReserveOracleUpdated(address indexed reserveOracle);
    event ForcedTransfer(address indexed from, address indexed to, uint256 amount);

    modifier onlyAgent() {
        require(agents[msg.sender] || msg.sender == owner(), "TOKEN: not agent");
        _;
    }

    constructor(
        string memory name_,
        string memory symbol_,
        address initialOwner,
        IIdentityRegistry identityRegistry_,
        ICompliance compliance_
    ) ERC20(name_, symbol_) Ownable(initialOwner) {
        require(address(identityRegistry_) != address(0), "TOKEN: zero registry");
        require(address(compliance_) != address(0), "TOKEN: zero compliance");
        identityRegistry = identityRegistry_;
        compliance = compliance_;
    }

    // ---- ERC-20 compliance hook ----

    /// @dev When true, the next `_update` bypasses wallet/partial freezes and the
    ///      compliance modules. Used only by regulatory actions (forced transfer,
    ///      recovery) that must seize or move frozen funds. Identity checks still apply.
    bool private _bypassFreeze;

    function _update(address from, address to, uint256 value) internal override {
        if (_bypassFreeze) {
            // Regulatory seizure/move: skip freeze + compliance, keep identity checks.
            if (from != address(0) && to != address(0)) {
                require(identityRegistry.contains(from) && identityRegistry.contains(to), "TOKEN: not verified");
            }
        } else if (from != address(0) && to != address(0)) {
            require(!frozen[from] && !frozen[to], "TOKEN: frozen");
            require(identityRegistry.contains(from) && identityRegistry.contains(to), "TOKEN: not verified");
            require(value <= transferableBalanceOf(from), "TOKEN: partially frozen");
            require(compliance.canTransfer(from, to, value), "TOKEN: compliance");
        } else if (from == address(0)) {
            // Mint: run the compliance modules too, so holder/balance caps apply at
            // issuance (not only on secondary transfers).
            require(compliance.canTransfer(from, to, value), "TOKEN: compliance");
        } else if (to == address(0)) {
            // Burn: an agent write-off must be able to burn frozen tokens, so only the
            // holder's own (non-agent) burn path is freeze-limited.
            if (!_isAgent(msg.sender)) {
                require(value <= transferableBalanceOf(from), "TOKEN: partially frozen");
            }
        }

        super._update(from, to, value);

        // Burning reduces the balance, so clamp any partial-freeze ledger to stay consistent.
        if (to == address(0) && frozenTokens[from] > balanceOf(from)) {
            frozenTokens[from] = balanceOf(from);
        }

        // Regulatory moves skip compliance hooks; the freeze bypass also makes the
        // compliance module set (which may itself consult freezes) unreliable.
        if (!_bypassFreeze) {
            if (from == address(0)) {
                compliance.created(to, value);
            } else if (to == address(0)) {
                compliance.destroyed(from, value);
            } else {
                compliance.transferred(from, to, value);
            }
        }
    }

    function _isAgent(address account) internal view returns (bool) {
        return agents[account] || account == owner();
    }

    // ---- Agent actions (ERC-3643 surface) ----

    /// @notice Mint new participations. When a reserve oracle is set, total supply
    ///         may never exceed the value of freshly attested offchain reserves.
    function mint(address to, uint256 amount) external onlyAgent {
        require(identityRegistry.contains(to), "TOKEN: recipient not verified");
        if (address(reserveOracle) != address(0)) {
            require(reserveOracle.isFullyBacked(totalSupply() + amount), "TOKEN: exceeds reserves");
        }
        _mint(to, amount);
    }

    function burn(address from, uint256 amount) external onlyAgent {
        _burn(from, amount);
    }

    /// @notice Freeze/unfreeze an entire wallet (all balance untransferable).
    function freeze(address wallet, bool frozen_) external onlyAgent {
        frozen[wallet] = frozen_;
        emit Frozen(wallet, frozen_);
    }

    /// @notice Partially freeze `amount` of a wallet's balance (ERC-3643 `freezePartialTokens`).
    /// @dev Accumulates: successive calls add to the frozen amount (capped at the balance),
    ///      they do not replace it.
    function freezePartialTokens(address wallet, uint256 amount) external onlyAgent {
        uint256 newFrozen = frozenTokens[wallet] + amount;
        require(balanceOf(wallet) >= newFrozen, "TOKEN: exceeds balance");
        frozenTokens[wallet] = newFrozen;
        emit TokensFrozen(wallet, amount);
    }

    /// @notice Unfreeze `amount` of a partially frozen balance (ERC-3643 `unfreezePartialTokens`).
    function unfreezePartialTokens(address wallet, uint256 amount) external onlyAgent {
        require(frozenTokens[wallet] >= amount, "TOKEN: exceeds frozen");
        frozenTokens[wallet] -= amount;
        emit TokensUnfrozen(wallet, amount);
    }

    /// @notice Regulatory forced transfer (e.g. court order). Seizes tokens regardless
    ///         of freeze state, but still requires the recipient to be verified.
    function forcedTransfer(address from, address to, uint256 amount) external onlyAgent {
        require(identityRegistry.contains(to), "TOKEN: recipient not verified");
        _bypassFreeze = true;
        _transfer(from, to, amount);
        _bypassFreeze = false;
        // Keep the partial-freeze ledger consistent with the reduced balance.
        if (frozenTokens[from] > balanceOf(from)) {
            frozenTokens[from] = balanceOf(from);
        }
        // The event reports the clamp above, so it must follow the transfer.
        // forge-lint: disable-next-line(reentrancy-events)
        emit ForcedTransfer(from, to, amount);
    }

    /// @notice Wallet recovery (ERC-3643 `recoveryAddress`): move the full balance from
    ///         a lost wallet to a verified replacement, then clear its freeze state.
    /// @dev Recovery is a regulatory action and must bypass the wallet/partial freeze
    ///      (a lost wallet is typically frozen first). The recipient must still be verified.
    /// @param lostWallet the inaccessible wallet
    /// @param newWallet  the replacement wallet (must be verified)
    /// @param investorOnchainID the investor's ONCHAINID (emitted for the audit trail)
    function recoveryAddress(address lostWallet, address newWallet, address investorOnchainID) external onlyAgent {
        require(newWallet != address(0) && newWallet != lostWallet, "TOKEN: bad new wallet");
        require(identityRegistry.contains(newWallet), "TOKEN: new wallet not verified");

        uint256 balance = balanceOf(lostWallet);
        if (balance > 0) {
            // Clear freeze state first, then move the whole balance via the bypass path.
            frozen[lostWallet] = false;
            frozenTokens[lostWallet] = 0;
            _bypassFreeze = true;
            _transfer(lostWallet, newWallet, balance);
            _bypassFreeze = false;
        } else {
            frozen[lostWallet] = false;
            frozenTokens[lostWallet] = 0;
        }

        // The event reports the completed recovery and the cleared freeze state, so it
        // must follow the transfer.
        // forge-lint: disable-next-line(reentrancy-events)
        emit RecoverySuccess(lostWallet, newWallet, investorOnchainID);
    }

    /// @notice Balance that may currently be transferred (excludes fully-frozen wallets
    ///         and partially frozen tokens).
    function transferableBalanceOf(address wallet) public view returns (uint256) {
        if (frozen[wallet]) return 0;
        uint256 bal = balanceOf(wallet);
        uint256 locked = frozenTokens[wallet];
        return bal > locked ? bal - locked : 0;
    }

    /// @inheritdoc IERC165
    function supportsInterface(bytes4 interfaceId) external pure returns (bool) {
        return interfaceId == ERC3643_TOKEN_INTERFACE_ID || interfaceId == type(IERC165).interfaceId;
    }

    function addAgent(address agent) external onlyOwner {
        require(agent != address(0), "TOKEN: zero agent");
        agents[agent] = true;
        emit AgentAdded(agent);
    }

    function removeAgent(address agent) external onlyOwner {
        agents[agent] = false;
        emit AgentRemoved(agent);
    }

    function setIdentityRegistry(address registry) external onlyOwner {
        require(registry != address(0), "TOKEN: zero registry");
        identityRegistry = IIdentityRegistry(registry);
        emit IdentityRegistryUpdated(registry);
    }

    function setCompliance(address compliance_) external onlyOwner {
        require(compliance_ != address(0), "TOKEN: zero compliance");
        compliance = ICompliance(compliance_);
        emit ComplianceUpdated(compliance_);
    }

    /// @notice Set or clear the Proof-of-Reserve oracle. Zero clears the check.
    function setReserveOracle(address reserveOracle_) external onlyOwner {
        reserveOracle = IReserveOracle(reserveOracle_);
        emit ReserveOracleUpdated(reserveOracle_);
    }

    /// @notice View helper mirroring ERC-3643 `canTransfer`.
    function canTransfer(address from, address to, uint256 amount) external view returns (bool) {
        if (frozen[from] || frozen[to]) return false;
        if (amount > transferableBalanceOf(from)) return false;
        if (!identityRegistry.contains(from) || !identityRegistry.contains(to)) return false;
        return compliance.canTransfer(from, to, amount);
    }
}
