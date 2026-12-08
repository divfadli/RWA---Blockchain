// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IERC165} from "./interfaces/IERC165.sol";
import {IAny2EVMMessageReceiver, ClientAny2EVMMessage} from "./interfaces/IAny2EVMMessageReceiver.sol";

interface IDistributionWaterfall {
    function distribute(uint256 tokenId, uint256 principal, uint256 yieldAmount, uint256 gross) external;
}

/**
 * @title CCIPRepaymentReceiver
 * @notice Receives a cross-chain repayment over Chainlink CCIP and drives the local
 *         distribution waterfall — so a debtor on another chain can repay a receivable
 *         denominated in a stablecoin held on this chain.
 *
 * Oracle:  Chainlink CCIP.
 * Trigger: the CCIP router (on the destination chain) delivers a message and calls
 *          `ccipReceive`; the router forwards the bridged settlement tokens alongside.
 *
 * Guards:  only the configured router may call `ccipReceive`; only configured source
 *          chains/senders are accepted; messageIds are de-duplicated against replay.
 *
 * Single responsibility: authenticate a CCIP message and hand its payload to the
 * waterfall. It does NOT price or custody assets beyond the delivered moment.
 *
 * NOT audit-ready — MVP blueprint template.
 */
contract CCIPRepaymentReceiver is IAny2EVMMessageReceiver, IERC165, Ownable2Step, ReentrancyGuard {
    using SafeERC20 for IERC20;

    /// @notice ERC-165 id for IAny2EVMMessageReceiver.
    bytes4 private constant CCIP_RECEIVER_INTERFACE_ID = type(IAny2EVMMessageReceiver).interfaceId;

    address public router;
    IDistributionWaterfall public waterfall;

    /// @notice The only token accepted as a cross-chain repayment (the settlement asset).
    IERC20 public immutable settlementToken;

    /// @notice Whitelisted source (chainSelector => sender address allowed to repay).
    mapping(uint64 => mapping(address => bool)) public allowedSender;

    /// @notice Processed CCIP message ids (replay protection).
    mapping(bytes32 => bool) public processed;

    event RepaymentReceived(
        bytes32 indexed messageId,
        uint64 indexed sourceChainSelector,
        address indexed sender,
        uint256 tokenId,
        uint256 principal,
        uint256 yieldAmount,
        uint256 gross
    );
    event RouterUpdated(address indexed router);
    event WaterfallUpdated(address indexed waterfall);
    event SenderAllowed(uint64 indexed sourceChainSelector, address indexed sender, bool allowed);

    modifier onlyRouter() {
        require(msg.sender == router, "CCIP: only router");
        _;
    }

    constructor(address initialOwner, address router_, address waterfall_, address settlementToken_)
        Ownable(initialOwner)
    {
        require(router_ != address(0), "CCIP: zero router");
        require(waterfall_ != address(0), "CCIP: zero waterfall");
        require(settlementToken_ != address(0), "CCIP: zero token");
        router = router_;
        waterfall = IDistributionWaterfall(waterfall_);
        settlementToken = IERC20(settlementToken_);
    }

    /// @inheritdoc IAny2EVMMessageReceiver
    /// @dev The bridged settlement tokens must be transferred to this contract before/
    ///      alongside delivery (CCIP token transfer), then this pulls them to the waterfall.
    function ccipReceive(ClientAny2EVMMessage calldata message) external nonReentrant onlyRouter {
        require(!processed[message.messageId], "CCIP: replay");
        processed[message.messageId] = true;

        address sender = _bytesToAddress(message.sender);
        require(allowedSender[message.sourceChainSelector][sender], "CCIP: untrusted sender");

        (uint256 tokenId, uint256 principal, uint256 yieldAmount, uint256 gross) =
            abi.decode(message.data, (uint256, uint256, uint256, uint256));

        // Move exactly the declared settlement amounts to the waterfall. Only the
        // configured settlement token is accepted, and only the declared amount per
        // entry is transferred (never the receiver's full balance).
        uint256 bridged = 0;
        uint256 n = message.destTokenAmounts.length;
        // Every entry is validated by `_settlementAmount` before any transfer happens, so
        // a bad entry reverts the whole message rather than leaving a partial bridge.
        // forge-lint: disable-start(calls-loop, require-revert-in-loop)
        for (uint256 i = 0; i < n; i++) {
            uint256 amount = _settlementAmount(message.destTokenAmounts[i].token, message.destTokenAmounts[i].amount);
            IERC20(settlementToken).safeTransfer(address(waterfall), amount);
            bridged += amount;
        }
        // forge-lint: disable-end(calls-loop, require-revert-in-loop)
        require(bridged == gross, "CCIP: bridged != gross");

        waterfall.distribute(tokenId, principal, yieldAmount, gross);

        // Reports the settled amounts, so it must follow the settlement call.
        // forge-lint: disable-start(reentrancy-events)
        emit RepaymentReceived(
            message.messageId, message.sourceChainSelector, sender, tokenId, principal, yieldAmount, gross
        );
        // forge-lint: disable-end(reentrancy-events)
    }

    /// @dev Validates one bridged entry and returns its amount to move.
    function _settlementAmount(address token, uint256 amount) internal view returns (uint256) {
        // Reached from the transfer loop above; failing fast here reverts the whole
        // message, which is the intended all-or-nothing behaviour.
        // forge-lint: disable-start(require-revert-in-loop)
        require(token == address(settlementToken), "CCIP: wrong token");
        require(amount > 0, "CCIP: zero amount");
        // forge-lint: disable-end(require-revert-in-loop)
        return amount;
    }

    function allowSender(uint64 sourceChainSelector, address sender, bool allowed) external onlyOwner {
        require(sender != address(0), "CCIP: zero sender");
        allowedSender[sourceChainSelector][sender] = allowed;
        emit SenderAllowed(sourceChainSelector, sender, allowed);
    }

    function setRouter(address router_) external onlyOwner {
        require(router_ != address(0), "CCIP: zero router");
        router = router_;
        emit RouterUpdated(router_);
    }

    function setWaterfall(address waterfall_) external onlyOwner {
        require(waterfall_ != address(0), "CCIP: zero waterfall");
        waterfall = IDistributionWaterfall(waterfall_);
        emit WaterfallUpdated(waterfall_);
    }

    function supportsInterface(bytes4 interfaceId) external pure returns (bool) {
        return interfaceId == CCIP_RECEIVER_INTERFACE_ID || interfaceId == type(IERC165).interfaceId;
    }

    function _bytesToAddress(bytes memory b) internal pure returns (address addr) {
        require(b.length == 20, "CCIP: bad sender length");
        assembly {
            addr := mload(add(b, 20))
        }
    }
}
