// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {FunctionsRequest} from "@chainlink/contracts/src/v0.8/functions/v1_0_0/libraries/FunctionsRequest.sol";
import {ChainlinkAttestor} from "../src/ChainlinkAttestor.sol";
import {MockFunctionsRouter} from "../src/mocks/MockFunctionsRouter.sol";
import {ReceivableRegistry} from "../src/ReceivableRegistry.sol";

/**
 * @notice Covers the live Chainlink Functions path: request encoding, router-gated
 *         fulfillment, response parsing, replay rejection, and registry integration.
 */
contract ChainlinkAttestorTest is Test {
    using FunctionsRequest for FunctionsRequest.Request;

    MockFunctionsRouter router;
    ChainlinkAttestor attestor;

    bytes32 constant DON_ID = bytes32("fun-ethereum-sepolia-1");
    uint64 constant SUB_ID = 42;
    bytes32 constant ASSET = keccak256("INV-2026-001");
    string constant SOURCE =
        "const r = await Functions.makeHttpRequest({url: args[0]}); return Functions.encodeString(r.data.status);";

    event AttestationRequested(bytes32 indexed requestId, bytes32 indexed assetId);
    event AttestationStored(bytes32 indexed assetId, uint256 faceValue, uint64 maturity);

    function setUp() public {
        router = new MockFunctionsRouter();
        attestor = new ChainlinkAttestor(address(this), address(router), DON_ID, SUB_ID);
    }

    function _args() internal pure returns (string[] memory args) {
        args = new string[](1);
        args[0] = "https://api.example.com/invoice/INV-2026-001";
    }

    /// @dev Issues a request and returns its id.
    function _request() internal returns (bytes32 requestId) {
        requestId = attestor.requestAttestation(ASSET, SOURCE, _args());
    }

    function test_requestGoesThroughTheRouter() public {
        bytes32 requestId = _request();

        assertEq(router.requestCount(), 1, "router should record one request");
        assertEq(router.lastRequestId(address(attestor)), requestId, "request id mismatch");

        (uint64 subId, bytes memory data, uint16 dataVersion, uint32 callbackGasLimit, bytes32 donId, address client) =
            router.requests(requestId);

        assertEq(subId, SUB_ID, "subscription not forwarded");
        assertEq(donId, DON_ID, "donId not forwarded");
        assertEq(callbackGasLimit, attestor.gasLimit(), "gas limit not forwarded");
        assertEq(dataVersion, 1, "unexpected request data version");
        assertEq(client, address(attestor), "client not recorded");
        assertGt(data.length, 0, "CBOR payload empty");
    }

    function test_requestRequiresOwnerAndAssetId() public {
        vm.prank(address(0xBEEF));
        vm.expectRevert();
        attestor.requestAttestation(ASSET, SOURCE, _args());

        vm.expectRevert(bytes("ATTESTOR: bad assetId"));
        attestor.requestAttestation(bytes32(0), SOURCE, _args());
    }

    function test_requestEmitsAssetId() public {
        // The router derives a deterministic id; the assetId topic is what matters here.
        bytes32 predicted = _predictRequestId(0);
        vm.expectEmit(true, true, false, true, address(attestor));
        emit AttestationRequested(predicted, ASSET);
        _request();
    }

    /// @dev Mirrors MockFunctionsRouter.sendRequest's id derivation for the first request.
    function _predictRequestId(uint256 nonce) internal view returns (bytes32) {
        bytes memory data = _encodeCbor(SOURCE, _args());
        return keccak256(abi.encode(address(attestor), SUB_ID, data, attestor.gasLimit(), DON_ID, nonce));
    }

    function _encodeCbor(string memory source, string[] memory args) internal pure returns (bytes memory) {
        FunctionsRequest.Request memory req;
        req.initializeRequestForInlineJavaScript(source);
        if (args.length > 0) req.setArgs(args);
        return req.encodeCBOR();
    }

    function test_routerDeliversAttestation() public {
        bytes32 requestId = _request();
        // Derive everything from the warp target so no pre-warp read is reused afterwards.
        uint256 deliveredAt = 1_800_000_000;
        uint64 maturity = uint64(deliveredAt + 30 days);

        vm.warp(deliveredAt);
        router.deliver(requestId, abi.encode(true, 100_000e6, maturity), "");

        assertTrue(attestor.isVerified(ASSET), "asset should be verified");
        (bool valid, uint256 faceValue, uint64 attestedMaturity) = attestor.attestation(ASSET);
        assertTrue(valid, "valid flag not stored");
        assertEq(faceValue, 100_000e6, "face value not stored");
        assertEq(attestedMaturity, maturity, "maturity not stored");
    }

    function test_onlyRouterCanFulfill() public {
        bytes32 requestId = _request();
        bytes memory response = abi.encode(true, 1e6, uint64(block.timestamp + 1 days));

        // Any address other than the router must be rejected by FunctionsClient.
        vm.prank(address(0xBAD));
        vm.expectRevert();
        attestor.handleOracleFulfillment(requestId, response, "");
    }

    function test_donErrorDoesNotAttest() public {
        bytes32 requestId = _request();

        vm.expectRevert(bytes("ATTESTOR: don error"));
        router.deliver(requestId, "", "upstream 500");

        assertFalse(attestor.isVerified(ASSET), "a failed request must not verify the asset");
    }

    function test_rejectsMalformedResponse() public {
        bytes32 requestId = _request();

        vm.expectRevert(bytes("ATTESTOR: bad response"));
        router.deliver(requestId, abi.encode(uint256(1)), "");
    }

    function test_replayIsRejected() public {
        bytes32 requestId = _request();
        bytes memory response = abi.encode(true, 1e6, uint64(block.timestamp + 1 days));
        router.deliver(requestId, response, "");

        // The pending request is consumed, so the same requestId cannot attest again.
        vm.expectRevert(bytes("ATTESTOR: unknown request"));
        router.deliver(requestId, abi.encode(false, 0, uint64(0)), "");
    }

    function test_unknownRequestReverts() public {
        // The router refuses a request id it never issued; and if one reached the consumer,
        // the consumer's own pending-request guard would reject it as well.
        vm.expectRevert(bytes("MOCKROUTER: unknown request"));
        router.deliver(keccak256("nope"), abi.encode(true, 1e6, uint64(0)), "");

        vm.prank(address(router));
        vm.expectRevert(bytes("ATTESTOR: unknown request"));
        attestor.handleOracleFulfillment(keccak256("nope"), abi.encode(true, 1e6, uint64(0)), "");
    }

    function test_registryMintsFromRouterAttestation() public {
        ReceivableRegistry registry = new ReceivableRegistry(address(this), address(attestor));
        uint64 maturity = uint64(block.timestamp + 30 days);

        bytes32 requestId = _request();
        router.deliver(requestId, abi.encode(true, 50_000e6, maturity), "");

        uint256 tokenId = registry.mintReceivable(address(0xA11CE), ASSET, "ipfs://meta", 50_000e6, maturity);
        assertEq(tokenId, 1, "unexpected token id");
        assertEq(registry.assetCount(), 1, "asset not counted");
    }

    function test_adminRotationIsGatedAndEventsFire() public {
        bytes32 newDon = bytes32("fun-ethereum-sepolia-2");
        vm.expectEmit(true, true, false, true, address(attestor));
        emit DonIdUpdated(DON_ID, newDon);
        attestor.setDonId(newDon);
        assertEq(attestor.donId(), newDon, "donId not updated");

        attestor.setSubscriptionId(7);
        assertEq(attestor.subscriptionId(), 7, "subscription not updated");

        vm.prank(address(0xBEEF));
        vm.expectRevert();
        attestor.setDonId(newDon);
    }

    function test_gasLimitIsBounded() public {
        vm.expectRevert(bytes("ATTESTOR: bad gas limit"));
        attestor.setGasLimit(1);

        vm.expectRevert(bytes("ATTESTOR: bad gas limit"));
        attestor.setGasLimit(5_000_000);

        attestor.setGasLimit(400_000);
        assertEq(attestor.gasLimit(), 400_000, "gas limit not updated");
    }

    function test_constructorRejectsZeroRouter() public {
        vm.expectRevert(bytes("ATTESTOR: zero router"));
        new ChainlinkAttestor(address(this), address(0), DON_ID, SUB_ID);
    }

    event DonIdUpdated(bytes32 indexed previousDonId, bytes32 indexed newDonId);
}
