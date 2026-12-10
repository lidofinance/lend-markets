// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {Test} from "forge-std/Test.sol";

import {MarketParams} from "@lido-lend/src/interfaces/IMorpho.sol";

import {ActivationParams} from "../../script/deploy/DeployMarketBase.s.sol";
import {ActivateMarketMotions} from "../../script/motions/ActivateMarketMotions.sol";
import {EasyTrackMotions, IEasyTrack, Motion, MotionSafeTransaction} from "../../script/motions/EasyTrackMotions.sol";

/// @dev A Safe whose `getTransactionHash` answers a fixed hash, unlike its own EIP-712 encoding.
contract WrongHashSafe {
    function domainSeparator() external pure returns (bytes32) {
        return bytes32(uint256(1));
    }

    function getTransactionHash(
        address,
        uint256,
        bytes calldata,
        uint8,
        uint256,
        uint256,
        uint256,
        address,
        address,
        uint256
    ) external pure returns (bytes32) {
        return bytes32(uint256(2));
    }
}

/// @dev A factory that names its trusted caller.
contract TrustedCallerFactory {
    address public trustedCaller;

    constructor(address caller) {
        trustedCaller = caller;
    }
}

/// @dev An Easy Track that keeps each motion's creator and start, and enacts a motion only once its window has passed.
contract WindowEasyTrack {
    uint256 public constant DURATION = 3 days;

    mapping(uint256 motionId => IEasyTrack.MotionRecord) internal _motions;
    mapping(uint256 motionId => bool) public enacted;
    uint256 internal _lastId;

    function createMotion(address factory, bytes calldata) external returns (uint256 motionId) {
        motionId = ++_lastId;
        IEasyTrack.MotionRecord storage m = _motions[motionId];
        (m.id, m.evmScriptFactory, m.creator, m.duration, m.startDate) =
        (motionId, factory, msg.sender, DURATION, block.timestamp);
    }

    function getMotion(uint256 motionId) external view returns (IEasyTrack.MotionRecord memory) {
        return _motions[motionId];
    }

    function enactMotion(uint256 motionId, bytes calldata) external {
        IEasyTrack.MotionRecord memory m = _motions[motionId];
        require(block.timestamp > m.startDate + m.duration, "objection window");
        enacted[motionId] = true;
    }
}

/// @notice How the motions of a set are found among those in flight, whatever their order, and how their trusted
///         caller's Safe transaction is built: a call to Easy Track for one motion, a MultiSend batch for several.
contract EasyTrackMotionsTest is Test {
    IEasyTrack internal constant EASY_TRACK = IEasyTrack(address(0xE7));
    address internal constant SAFE = address(0x5AFE);

    address internal factory = address(new TrustedCallerFactory(SAFE));

    // ---
    // THE MOTION IN FLIGHT
    // ---

    function test_motionOf_firstMatch_pastAnEmptySlot() public view {
        ActivationParams memory p = _params();
        // An empty slot first, a motion of another factory: its id is zero.
        uint256[] memory ids = new uint256[](3);
        address[] memory factories = new address[](3);
        bytes[] memory calldatas = new bytes[](3);
        (ids[1], factories[1], calldatas[1]) = (7, factory, abi.encode(p));
        (ids[2], factories[2], calldatas[2]) = (9, factory, abi.encode(p));
        assertEq(this.motionOf(ids, factories, calldatas, p), 7, "the first match");
    }

    function test_motionOf_anotherMarket_isSkipped() public view {
        ActivationParams memory p = _params();
        ActivationParams memory other = _params();
        other.marketParams.lltv -= 0.01e18;
        assertEq(this.motionOf(_ids(8, 7), _factories(factory, factory), _calldatas(other, p), p), 7, "past it");
        assertEq(this.motionOf(_ids(8), _factories(factory), _calldatas(other), p), 0, "no motion of the market");
    }

    function test_motionOf_anotherFactory_isSkipped() public view {
        ActivationParams memory p = _params();
        ActivationParams memory other = _params();
        other.fee = 0;
        assertEq(this.motionOf(_ids(8), _factories(address(0xFAC2)), _calldatas(other), p), 0, "not the factory's");
    }

    function testRevert_motionOf_otherParamsAfterTheMatch() public {
        ActivationParams memory p = _params();
        ActivationParams memory other = _params();
        other.fee = 0;
        vm.expectRevert(abi.encodeWithSelector(EasyTrackMotions.MotionInFlightWithOtherParams.selector, 8));
        this.motionOf(_ids(7, 8), _factories(factory, factory), _calldatas(p, other), p);
    }

    function testRevert_motionOf_otherParamsBeforeTheMatch() public {
        ActivationParams memory p = _params();
        ActivationParams memory other = _params();
        other.controller = address(0xC2);
        vm.expectRevert(abi.encodeWithSelector(EasyTrackMotions.MotionInFlightWithOtherParams.selector, 8));
        this.motionOf(_ids(8, 7), _factories(factory, factory), _calldatas(other, p), p);
    }

    // ---
    // THE SAFE TRANSACTION
    // ---

    function test_safeTransaction_oneMotion_callsEasyTrack() public view {
        Motion[] memory motions = new Motion[](1);
        motions[0] = _motion(_params());
        MotionSafeTransaction memory t = EasyTrackMotions.safeTransaction(EASY_TRACK, motions);
        assertEq(t.safe, SAFE, "the trusted caller");
        assertEq(t.to, address(EASY_TRACK), "to Easy Track");
        assertEq(t.operation, 0, "a call");
        assertEq(t.data, abi.encodeCall(IEasyTrack.createMotion, (factory, abi.encode(_params()))), "createMotion");
    }

    /// @dev A MultiSend batch packs each transaction as its operation, target, value, data length and data.
    function test_safeTransaction_severalMotions_batchThroughMultiSend() public view {
        ActivationParams memory other = _params();
        other.marketParams.lltv -= 0.01e18;
        Motion[] memory motions = new Motion[](2);
        (motions[0], motions[1]) = (_motion(_params()), _motion(other));
        MotionSafeTransaction memory t = EasyTrackMotions.safeTransaction(EASY_TRACK, motions);
        bytes memory first = abi.encodeCall(IEasyTrack.createMotion, (factory, abi.encode(_params())));
        bytes memory second = abi.encodeCall(IEasyTrack.createMotion, (factory, abi.encode(other)));
        bytes memory packed = abi.encodePacked(
            uint8(0),
            address(EASY_TRACK),
            uint256(0),
            first.length,
            first,
            uint8(0),
            address(EASY_TRACK),
            uint256(0),
            second.length,
            second
        );
        assertEq(t.to, EasyTrackMotions.MULTI_SEND_CALL_ONLY, "to MultiSendCallOnly");
        assertEq(t.operation, 1, "a delegate call");
        assertEq(t.data, abi.encodeWithSignature("multiSend(bytes)", packed), "the packed batch");
    }

    function testRevert_safeTransaction_mixedTrustedCallers() public {
        address otherFactory = address(new TrustedCallerFactory(address(0xBAD)));
        vm.expectRevert(abi.encodeWithSelector(EasyTrackMotions.MixedTrustedCallers.selector, SAFE, address(0xBAD)));
        this.safeTransactionOfTwoFactories(otherFactory);
    }

    /// @dev The safeTxHash is the EIP-712 hash of the domain and the Safe transaction's message, recomputed here.
    function testRevert_safeHashes_differFromTheSafes() public {
        MotionSafeTransaction memory t = MotionSafeTransaction({
            safe: address(new WrongHashSafe()), to: address(EASY_TRACK), data: hex"01", operation: 0
        });
        bytes32 message = keccak256(
            abi.encode(
                EasyTrackMotions.SAFE_TX_TYPEHASH,
                t.to,
                uint256(0),
                keccak256(t.data),
                uint8(0),
                uint256(0),
                uint256(0),
                uint256(0),
                address(0),
                address(0),
                uint256(7)
            )
        );
        bytes32 computed = keccak256(abi.encodePacked(hex"1901", bytes32(uint256(1)), message));
        vm.expectRevert(
            abi.encodeWithSelector(EasyTrackMotions.SafeTxHashDiffers.selector, computed, bytes32(uint256(2)))
        );
        this.safeHashesOf(t, 7);
    }

    // ---
    // ENACTMENT IN PROCESS
    // ---

    /// @dev Motions of factories with other trusted callers, one in flight and one new: the new one is created by its
    ///      own factory's trusted caller, and both are enacted once the new one's window has passed.
    function test_enactInProcess_eachFromItsTrustedCaller_inOneWindow() public {
        WindowEasyTrack easyTrack = new WindowEasyTrack();
        vm.prank(SAFE);
        uint256 inFlight = easyTrack.createMotion(factory, "");
        skip(1 days);
        uint256 created = block.timestamp;
        Motion[] memory motions = new Motion[](2);
        (motions[0], motions[1]) = (_motion(_params()), _motion(_params()));
        motions[1].factory = address(new TrustedCallerFactory(address(0xB0B)));

        uint256[] memory ids =
            EasyTrackMotions.enactInProcess(IEasyTrack(address(easyTrack)), motions, _ids(inFlight, 0));

        assertEq(ids[0], inFlight, "the motion in flight");
        assertEq(easyTrack.getMotion(ids[1]).creator, address(0xB0B), "from its factory's trusted caller");
        assertEq(block.timestamp, created + easyTrack.DURATION() + 1, "one window, from the new motion's start");
        assertTrue(easyTrack.enacted(ids[0]) && easyTrack.enacted(ids[1]), "both enacted");
    }

    // ---
    // THE MOTIONS A NODE CREATED
    // ---

    function test_assignCreated_givesTheNewMotionsInOrder() public view {
        uint256[] memory ids = new uint256[](3);
        ids[1] = 1225;
        uint256[] memory before = new uint256[](3);
        (before[0], before[1], before[2]) = (1223, 1224, 1225);
        uint256[] memory afterward = new uint256[](5);
        (afterward[0], afterward[1], afterward[2], afterward[3], afterward[4]) = (1223, 1224, 1225, 1226, 1227);
        uint256[] memory assigned = this.assignCreatedOf(ids, before, afterward);
        assertEq(assigned[0], 1226, "the first new motion to the first empty slot");
        assertEq(assigned[1], 1225, "a motion in flight stays");
        assertEq(assigned[2], 1227, "the second new motion to the next empty slot");
    }

    function testRevert_assignCreated_aSlotLeftEmpty() public {
        uint256[] memory ids = new uint256[](2);
        uint256[] memory before = new uint256[](1);
        before[0] = 1;
        uint256[] memory afterward = new uint256[](2);
        (afterward[0], afterward[1]) = (1, 2);
        vm.expectRevert(abi.encodeWithSelector(EasyTrackMotions.MotionNotCreated.selector, 1));
        this.assignCreatedOf(ids, before, afterward);
    }

    function safeHashesOf(MotionSafeTransaction memory t, uint256 nonce) external view returns (bytes32) {
        (,, bytes32 safeTxHash) = EasyTrackMotions.safeHashes(t, nonce);
        return safeTxHash;
    }

    function assignCreatedOf(uint256[] memory ids, uint256[] memory before, uint256[] memory afterward)
        external
        pure
        returns (uint256[] memory)
    {
        EasyTrackMotions.assignCreated(ids, before, afterward);
        return ids;
    }

    /// @dev `EasyTrackMotions.motionOf` in a call of its own, so that a test can expect its revert.
    function motionOf(
        uint256[] memory ids,
        address[] memory factories,
        bytes[] memory calldatas,
        ActivationParams memory p
    ) external view returns (uint256) {
        return EasyTrackMotions.motionOf(ids, factories, calldatas, _motion(p));
    }

    /// @dev The Safe transaction of two motions, the second of `otherFactory`, in a call of its own.
    function safeTransactionOfTwoFactories(address otherFactory) external view returns (MotionSafeTransaction memory) {
        Motion[] memory motions = new Motion[](2);
        (motions[0], motions[1]) = (_motion(_params()), _motion(_params()));
        motions[1].factory = otherFactory;
        return EasyTrackMotions.safeTransaction(EASY_TRACK, motions);
    }

    function _motion(ActivationParams memory p) private view returns (Motion memory) {
        return Motion({factory: factory, motionCalldata: abi.encode(p), subjectOf: ActivateMarketMotions.subjectOf});
    }

    function _params() private pure returns (ActivationParams memory) {
        return ActivationParams({
            marketParams: MarketParams(address(0xA1), address(0xA2), address(0xA3), address(0xA4), 0.9e18),
            irmConfig: address(0xB1),
            controller: address(0xC1),
            enableSettlement: true,
            steward: address(0xD1),
            pauserCommittee: address(0xE1),
            preseedVault: address(0xF1),
            fee: 0.1e18
        });
    }

    function _ids(uint256 a) private pure returns (uint256[] memory ids) {
        ids = new uint256[](1);
        ids[0] = a;
    }

    function _ids(uint256 a, uint256 b) private pure returns (uint256[] memory ids) {
        ids = new uint256[](2);
        (ids[0], ids[1]) = (a, b);
    }

    function _factories(address a) private pure returns (address[] memory f) {
        f = new address[](1);
        f[0] = a;
    }

    function _factories(address a, address b) private pure returns (address[] memory f) {
        f = new address[](2);
        (f[0], f[1]) = (a, b);
    }

    function _calldatas(ActivationParams memory a) private pure returns (bytes[] memory c) {
        c = new bytes[](1);
        c[0] = abi.encode(a);
    }

    function _calldatas(ActivationParams memory a, ActivationParams memory b) private pure returns (bytes[] memory c) {
        c = new bytes[](2);
        (c[0], c[1]) = (abi.encode(a), abi.encode(b));
    }
}
