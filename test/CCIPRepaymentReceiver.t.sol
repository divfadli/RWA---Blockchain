// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {CCIPRepaymentReceiver} from "../src/CCIPRepaymentReceiver.sol";
import {DistributionWaterfall, IFundingVault} from "../src/DistributionWaterfall.sol";
import {MockERC20} from "../src/mocks/MockERC20.sol";
import {
    ClientAny2EVMMessage,
    ClientEVMTokenAmount,
    IAny2EVMMessageReceiver
} from "../src/interfaces/IAny2EVMMessageReceiver.sol";

/// @notice Minimal vault stub that records the repayment callback.
contract VaultStub is IFundingVault {
    uint256 public lastTokenId;
    uint256 public lastPrincipal;
    uint256 public lastYield;

    function onRepayment(uint256 tokenId, uint256 principal, uint256 yieldAmount) external {
        lastTokenId = tokenId;
        lastPrincipal = principal;
        lastYield = yieldAmount;
    }
}

contract CCIPRepaymentReceiverTest is Test {
    MockERC20 usdc;
    VaultStub vault;
    DistributionWaterfall waterfall;
    CCIPRepaymentReceiver receiver;

    address owner = address(this);
    address router = makeAddr("router");
    address debtorChainSender = makeAddr("debtor-chain-sender");

    uint64 constant SOURCE_CHAIN = 5009297550715157269; // some CCIP chain selector
    bytes32 constant MESSAGE_ID = keccak256("msg-1");

    function setUp() public {
        usdc = new MockERC20("USD Coin", "USDC");
        vault = new VaultStub();
        waterfall = new DistributionWaterfall(owner, usdc, owner, 50); // 0.5% fee
        waterfall.setVault(address(vault));

        receiver = new CCIPRepaymentReceiver(owner, router, address(waterfall), address(usdc));
        waterfall.setDistributor(address(receiver)); // let the receiver drive distribution
        receiver.allowSender(SOURCE_CHAIN, debtorChainSender, true);
    }

    function _message(bytes32 id, bytes memory data, ClientEVMTokenAmount[] memory tokens)
        internal
        view
        returns (ClientAny2EVMMessage memory)
    {
        return ClientAny2EVMMessage({
            messageId: id,
            sourceChainSelector: SOURCE_CHAIN,
            sender: abi.encodePacked(debtorChainSender),
            data: data,
            destTokenAmounts: tokens
        });
    }

    function _deliver(ClientAny2EVMMessage memory msg_) internal {
        vm.prank(router);
        receiver.ccipReceive(msg_);
    }

    function test_successfulCrossChainRepayment() public {
        uint256 principal = 95_000e6;
        uint256 yieldAmount = 4_500e6;
        uint256 gross = 100_000e6;

        // Debtor's bridged tokens land on the receiver.
        usdc.mint(address(receiver), gross);

        ClientEVMTokenAmount[] memory tokens = new ClientEVMTokenAmount[](1);
        tokens[0] = ClientEVMTokenAmount({token: address(usdc), amount: gross});

        ClientAny2EVMMessage memory m =
            _message(MESSAGE_ID, abi.encode(uint256(1), principal, yieldAmount, gross), tokens);

        _deliver(m);

        // Vault was credited; receiver holds nothing; fee paid out.
        assertEq(vault.lastTokenId(), 1);
        assertEq(vault.lastPrincipal(), principal);
        assertEq(usdc.balanceOf(address(receiver)), 0);
        assertTrue(receiver.processed(MESSAGE_ID));
    }

    function test_onlyRouterCanDeliver() public {
        ClientEVMTokenAmount[] memory tokens = new ClientEVMTokenAmount[](0);
        ClientAny2EVMMessage memory m = _message(MESSAGE_ID, abi.encode(uint256(1), 1, 1, 2), tokens);

        vm.prank(makeAddr("stranger"));
        vm.expectRevert("CCIP: only router");
        receiver.ccipReceive(m);
    }

    function test_untrustedSenderRejected() public {
        ClientEVMTokenAmount[] memory tokens = new ClientEVMTokenAmount[](0);
        ClientAny2EVMMessage memory m = _message(MESSAGE_ID, abi.encode(uint256(1), 1, 1, 2), tokens);
        m.sender = abi.encodePacked(makeAddr("attacker"));

        vm.prank(router);
        vm.expectRevert("CCIP: untrusted sender");
        receiver.ccipReceive(m);
    }

    function test_replayRejected() public {
        uint256 gross = 100_000e6;
        usdc.mint(address(receiver), gross);
        ClientEVMTokenAmount[] memory tokens = new ClientEVMTokenAmount[](1);
        tokens[0] = ClientEVMTokenAmount({token: address(usdc), amount: gross});
        ClientAny2EVMMessage memory m = _message(MESSAGE_ID, abi.encode(uint256(1), 95_000e6, 4_500e6, gross), tokens);

        _deliver(m);

        // A second delivery of the same message id must revert.
        usdc.mint(address(receiver), gross);
        vm.prank(router);
        vm.expectRevert("CCIP: replay");
        receiver.ccipReceive(m);
    }

    function test_bridgedAmountMustMatchGross() public {
        // Only 50k bridged but gross claims 100k.
        usdc.mint(address(receiver), 50_000e6);
        ClientEVMTokenAmount[] memory tokens = new ClientEVMTokenAmount[](1);
        tokens[0] = ClientEVMTokenAmount({token: address(usdc), amount: 50_000e6});
        ClientAny2EVMMessage memory m =
            _message(MESSAGE_ID, abi.encode(uint256(1), 47_500e6, 2_250e6, 100_000e6), tokens);

        vm.prank(router);
        vm.expectRevert("CCIP: bridged != gross");
        receiver.ccipReceive(m);
    }

    function test_rejectsNonSettlementToken() public {
        MockERC20 fake = new MockERC20("Fake", "FAKE");
        fake.mint(address(receiver), 100_000e6);
        ClientEVMTokenAmount[] memory tokens = new ClientEVMTokenAmount[](1);
        tokens[0] = ClientEVMTokenAmount({token: address(fake), amount: 100_000e6});
        ClientAny2EVMMessage memory m =
            _message(MESSAGE_ID, abi.encode(uint256(1), 95_000e6, 4_500e6, 100_000e6), tokens);

        vm.prank(router);
        vm.expectRevert("CCIP: wrong token");
        receiver.ccipReceive(m);
    }

    function test_transfersOnlyDeclaredAmount() public {
        // Receiver holds MORE than the declared amount; only the declared amount moves.
        uint256 gross = 100_000e6;
        usdc.mint(address(receiver), 250_000e6); // 150k extra sitting here
        ClientEVMTokenAmount[] memory tokens = new ClientEVMTokenAmount[](1);
        tokens[0] = ClientEVMTokenAmount({token: address(usdc), amount: gross});
        ClientAny2EVMMessage memory m = _message(MESSAGE_ID, abi.encode(uint256(1), 95_000e6, 4_500e6, gross), tokens);

        _deliver(m);

        // Exactly `gross` moved to the waterfall; the extra 150k stays put.
        assertEq(usdc.balanceOf(address(receiver)), 150_000e6);
        assertEq(usdc.balanceOf(address(waterfall)), 0); // waterfall forwards it all out
    }

    function test_supportsReceiverInterface() public view {
        assertTrue(receiver.supportsInterface(type(IAny2EVMMessageReceiver).interfaceId));
    }

    function test_ownerCanManageTrust() public {
        address newSender = makeAddr("new-sender");
        receiver.allowSender(SOURCE_CHAIN, newSender, true);
        assertTrue(receiver.allowedSender(SOURCE_CHAIN, newSender));

        receiver.allowSender(SOURCE_CHAIN, newSender, false);
        assertFalse(receiver.allowedSender(SOURCE_CHAIN, newSender));
    }
}
