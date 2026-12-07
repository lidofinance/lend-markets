// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {Test} from "forge-std/Test.sol";

import {ILidoLend} from "@lido-lend/src/interfaces/ILidoLend.sol";
import {MarketParamsLib} from "@lido-lend/src/libraries/MarketParamsLib.sol";

import {ActivationParams, DeployMarketBase} from "../../script/deploy/DeployMarketBase.s.sol";
import {DeployUsdcUsdyMainnet} from "../../script/deploy/mainnet/markets/DeployUsdcUsdyMainnet.s.sol";
import {DeployWethWstethMainnet} from "../../script/deploy/mainnet/markets/DeployWethWstethMainnet.s.sol";
import {RecordedProtocol} from "../../script/lib/RecordedProtocol.sol";
import {ActivateMarketMotions} from "../../script/motions/ActivateMarketMotions.sol";
import {
    EasyTrackMotions,
    IEasyTrack,
    IEVMScriptExecutor,
    Motion,
    MotionSafeTransaction
} from "../../script/motions/EasyTrackMotions.sol";
import {MotionBase} from "../../script/motions/MotionBase.s.sol";
import {
    ActivateWethWstethMainnet
} from "../../script/motions/mainnet/enacted/2026_11_27_ActivateWethWstethMainnet.s.sol";

/// @notice The motion scripts against mainnet's Easy Track, around motion 1225, which activates WETH/wstETH: the Safe
///         transaction that created it, finding it in flight, enacting it, and the checks that refuse another chain,
///         another motion for the market and a market without a record.
contract MotionScriptsTest is Test {
    /// @dev The block before the Safe created motion 1225: the factory is registered, the Preseeder funded, nonce 1.
    uint256 internal constant BEFORE_MOTION = 26505623;
    /// @dev A block before Easy Track registered the activation factory.
    uint256 internal constant BEFORE_REGISTRATION = 26470275;
    /// @dev A block in motion 1225's objection window.
    uint256 internal constant MOTION_IN_FLIGHT = 26512700;
    uint256 internal constant MOTION_ID = 1225;
    uint256 internal constant MOTION_NONCE = 1;
    /// @dev The `ExecutionSuccess` hash of the Safe transaction that created motion 1225 (`0xeffcd92b…`).
    bytes32 internal constant MOTION_SAFE_TX_HASH = 0xab809eedce1f7225ea80e0d2c3d690424e3d777c50ff6de0f1f2f7d5872a8ba0;
    address internal constant TRUSTED_CALLER = 0x4f29aA4c299e17176b48c41D67ee97aE673d29bC;
    address internal constant CORE = 0x026a770badc7126c7252Ef8d407E5b9C56147491;

    ActivateWethWstethMainnet internal script;
    IEasyTrack internal easyTrack;

    function _fork(uint256 blockNumber) internal {
        vm.createSelectFork(vm.envString("RPC_URL"), blockNumber);
        script = new ActivateWethWstethMainnet();
        easyTrack = IEasyTrack(IEVMScriptExecutor(RecordedProtocol.current().executor).easyTrack());
    }

    // ---
    // THE SAFE TRANSACTION
    // ---

    function test_safeTransaction_isTheOneThatCreatedTheMotion() public {
        _fork(BEFORE_MOTION);
        (MotionSafeTransaction memory t, bytes32 domainHash, bytes32 messageHash, bytes32 safeTxHash) =
            script.safeTransaction(MOTION_NONCE);
        assertEq(safeTxHash, MOTION_SAFE_TX_HASH, "the hash the Safe executed");
        assertEq(safeTxHash, keccak256(abi.encodePacked(hex"1901", domainHash, messageHash)), "EIP-712 of its parts");
        assertEq(t.safe, TRUSTED_CALLER, "the factory's trusted caller");
        assertEq(t.to, address(easyTrack), "a call to Easy Track");
        assertEq(t.operation, 0, "not a batch");
    }

    /// @dev `safeHashes` checks its safeTxHash against the Safe's own `getTransactionHash`.
    function test_safeTransaction_ofTwoMotions_hashesAsTheSafe() public {
        _fork(BEFORE_MOTION);
        Motion[] memory motions = new Motion[](2);
        motions[0] = ActivateMarketMotions.motion(new DeployWethWstethMainnet().recordedActivationParams());
        motions[1] = ActivateMarketMotions.motion(_otherMarket());
        MotionSafeTransaction memory t = EasyTrackMotions.safeTransaction(easyTrack, motions);
        (,, bytes32 safeTxHash) = EasyTrackMotions.safeHashes(t, MOTION_NONCE);
        assertEq(t.to, EasyTrackMotions.MULTI_SEND_CALL_ONLY, "a batch through MultiSendCallOnly");
        assertEq(t.operation, 1, "a delegate call");
        assertTrue(safeTxHash != MOTION_SAFE_TX_HASH, "another transaction");
    }

    // ---
    // THE MOTION IN FLIGHT
    // ---

    function test_findOnChain_findsTheMotionInFlight() public {
        _fork(MOTION_IN_FLIGHT);
        assertEq(script.findOnChain()[0], MOTION_ID, "motion 1225");
    }

    function test_findOnChain_noneBeforeTheMotion() public {
        _fork(BEFORE_MOTION);
        assertEq(script.findOnChain()[0], 0, "not created yet");
    }

    function testRevert_inFlight_otherParamsForTheMarket() public {
        _fork(MOTION_IN_FLIGHT);
        ActivationParams memory other = new DeployWethWstethMainnet().recordedActivationParams();
        other.fee = 0;
        vm.expectRevert(abi.encodeWithSelector(EasyTrackMotions.MotionInFlightWithOtherParams.selector, MOTION_ID));
        this.inFlightOf(other);
    }

    /// @dev The same market params with another controller are the same market, as after a redeploy of its controller.
    function testRevert_inFlight_otherControllerForTheMarketParams() public {
        _fork(MOTION_IN_FLIGHT);
        ActivationParams memory other = new DeployWethWstethMainnet().recordedActivationParams();
        other.controller = makeAddr("motionScripts.otherController");
        vm.expectRevert(abi.encodeWithSelector(EasyTrackMotions.MotionInFlightWithOtherParams.selector, MOTION_ID));
        this.inFlightOf(other);
    }

    function test_inFlight_anotherMarket_isNotThisMarkets() public {
        _fork(MOTION_IN_FLIGHT);
        assertEq(this.inFlightOf(_otherMarket()), 0, "no motion for the other market");
    }

    // ---
    // ENACTMENT
    // ---

    function test_enactInProcess_enactsTheMotionInFlight() public {
        _fork(MOTION_IN_FLIGHT);
        ActivationParams memory params = new DeployWethWstethMainnet().recordedActivationParams();
        assertEq(script.enactInProcess()[0], MOTION_ID, "motion 1225");
        _assertCreatedAndEnacted(params, MOTION_ID);
    }

    function test_enactInProcess_createsAndEnactsAMotionOfItsOwn() public {
        _fork(BEFORE_MOTION);
        ActivationParams memory params = new DeployWethWstethMainnet().recordedActivationParams();
        Motion[] memory motions = new Motion[](1);
        motions[0] = ActivateMarketMotions.motion(params);
        uint256 motionId = EasyTrackMotions.enactInProcess(easyTrack, motions)[0];
        assertTrue(motionId != 0, "a new motion");
        _assertCreatedAndEnacted(params, motionId);
    }

    // ---
    // REFUSALS
    // ---

    function testRevert_pinnedMotion_notInFlight() public {
        _fork(BEFORE_MOTION);
        vm.expectRevert(abi.encodeWithSelector(MotionBase.PinnedMotionDiffers.selector, 0, MOTION_ID, 0));
        script.enactInProcess();
    }

    function testRevert_printSafeTransaction_motionAlreadyCreated() public {
        _fork(MOTION_IN_FLIGHT);
        vm.expectRevert(abi.encodeWithSelector(MotionBase.MotionAlreadyCreated.selector, 0, MOTION_ID));
        script.printSafeTransaction();
    }

    /// @dev An enacted motion leaves the motions in flight; its pinned id still refuses a second transaction.
    function testRevert_printSafeTransaction_afterEnactment() public {
        _fork(MOTION_IN_FLIGHT);
        script.enactInProcess();
        vm.expectRevert(abi.encodeWithSelector(MotionBase.MotionAlreadyCreated.selector, 0, MOTION_ID));
        script.printSafeTransaction(MOTION_NONCE);
    }

    /// @dev Before DAO vote 207, Easy Track did not register the activation factory.
    function testRevert_printSafeTransaction_factoryNotRegistered() public {
        _fork(BEFORE_REGISTRATION);
        vm.expectRevert(
            abi.encodeWithSelector(MotionBase.FactoryNotRegistered.selector, RecordedProtocol.activateMarketFactory())
        );
        script.printSafeTransaction(MOTION_NONCE);
    }

    function testRevert_anotherChain() public {
        _fork(MOTION_IN_FLIGHT);
        vm.chainId(560048);
        vm.expectRevert(abi.encodeWithSelector(MotionBase.WrongChain.selector, 1, 560048));
        script.findOnChain();
    }

    function testRevert_marketWithoutRecord() public {
        _fork(MOTION_IN_FLIGHT);
        DeployUsdcUsdyMainnet unrecorded = new DeployUsdcUsdyMainnet();
        vm.expectRevert(DeployMarketBase.NothingToActivate.selector);
        unrecorded.recordedActivationParams();
    }

    /// @dev `EasyTrackMotions.inFlight` of one activation in a call of its own, so that a test can expect its revert.
    function inFlightOf(ActivationParams memory params) external returns (uint256) {
        Motion[] memory motions = new Motion[](1);
        motions[0] = ActivateMarketMotions.motion(params);
        return EasyTrackMotions.inFlight(easyTrack, motions)[0];
    }

    /// @dev The WETH/wstETH market's activation at another LLTV: another market.
    function _otherMarket() internal returns (ActivationParams memory other) {
        other = new DeployWethWstethMainnet().recordedActivationParams();
        other.marketParams.lltv -= 0.01e18;
    }

    function _assertCreatedAndEnacted(ActivationParams memory params, uint256 motionId) internal view {
        assertTrue(ILidoLend(CORE).market(MarketParamsLib.id(params.marketParams)).lastUpdate != 0, "the market");
        IEasyTrack.MotionRecord[] memory motions = easyTrack.getMotions();
        for (uint256 i; i < motions.length; ++i) {
            assertTrue(motions[i].id != motionId, "the motion left the motions in flight");
        }
    }
}
