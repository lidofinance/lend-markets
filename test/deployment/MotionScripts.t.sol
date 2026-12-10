// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {Test} from "forge-std/Test.sol";

import {ILidoLend} from "@lido-lend/src/interfaces/ILidoLend.sol";
import {Id} from "@lido-lend/src/interfaces/IMorpho.sol";
import {MarketParamsLib} from "@lido-lend/src/libraries/MarketParamsLib.sol";

import {LidoLendMarketController} from "../../src/controllers/LidoLendMarketController.sol";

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
import {MarketManagerActionsMotions} from "../../script/motions/MarketManagerActionsMotions.sol";
import {MotionBase} from "../../script/motions/MotionBase.s.sol";
import {PendingMotions} from "../../script/motions/PendingMotions.s.sol";
import {
    ActivateWethWstethMainnet
} from "../../script/motions/mainnet/enacted/2026_11_27_ActivateWethWstethMainnet.s.sol";

bytes32 constant WETH_WSTETH = 0xe4af8961b4e5a779b85d8c461be1007e4b78a7933976e0a5f23121682020de29;

/// @dev A pending script without activations: the WETH/wstETH supply cap.
contract SupplyCapScript is MotionBase {
    function chainId() public pure override returns (uint256) {
        return 1;
    }

    function _motions() internal view override returns (Motion[] memory motions) {
        motions = new Motion[](1);
        motions[0] = MarketManagerActionsMotions.setSupplyCap(WETH_WSTETH, 6_000 ether);
    }
}

/// @dev A pending script without activations: the WETH/wstETH fee.
contract FeeScript is MotionBase {
    function chainId() public pure override returns (uint256) {
        return 1;
    }

    function _motions() internal view override returns (Motion[] memory motions) {
        motions = new Motion[](1);
        motions[0] = MarketManagerActionsMotions.setFee(WETH_WSTETH, 0.05e18);
    }
}

/// @dev A pending script that activates a market without a record.
contract UnrecordedActivationScript is MotionBase {
    function chainId() public pure override returns (uint256) {
        return 1;
    }

    function _motions() internal override returns (Motion[] memory motions) {
        motions = new Motion[](1);
        motions[0] = ActivateMarketMotions.motion(new DeployUsdcUsdyMainnet().recordedActivationParams());
    }
}

/// @notice The motion scripts against mainnet's Easy Track, around motion 1225, which activates WETH/wstETH: the Safe
///         transaction that created it, finding it in flight, enacting it, and the checks that refuse another chain,
///         another motion for the market and a market without a record. Then pending scripts enacted as one set.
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
    address internal constant CONTROLLER = 0xCF1B266d320CA9c0d4e13eF2C46465962F040e88;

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

    // ---
    // PENDING SCRIPTS AS ONE SET
    // ---

    function test_pendingMotions_scriptsInOneWindow() public {
        PendingMotions pending = _forkAfterActivation();
        uint256 start = block.timestamp;
        pending.enactInProcess(_list(new SupplyCapScript(), new FeeScript()));
        assertEq(block.timestamp, start + easyTrack.motionDuration() + 1, "one objection window");
        assertEq(LidoLendMarketController(CONTROLLER).supplyCap(), 6_000 ether, "the supply cap");
        assertEq(ILidoLend(CORE).market(Id.wrap(WETH_WSTETH)).fee, 0.05e18, "the fee");
    }

    /// @dev The chain holds the set: the same set enacts nothing there, from another `PendingMotions` too.
    function test_pendingMotions_sameSetAgain_enactsNothing() public {
        PendingMotions pending = _forkAfterActivation();
        MotionBase[] memory list = _list(new SupplyCapScript(), new FeeScript());
        pending.enactInProcess(list);
        uint256 enactedAt = block.timestamp;
        assertEq(new PendingMotions().enactInProcess(list).length, 0, "no motion");
        assertEq(block.timestamp, enactedAt, "no objection window");
    }

    /// @dev Left out: an activation script whose market is on the core, unpinned here, and one whose market has no
    ///      record.
    function test_pendingMotions_leavesOutActivatedAndUnrecorded() public {
        PendingMotions pending = _forkAfterActivation();
        vm.mockCall(address(script), abi.encodeCall(MotionBase.motionIds, ()), abi.encode(new uint256[](0)));
        MotionBase[] memory list = new MotionBase[](3);
        (list[0], list[1], list[2]) = (script, new UnrecordedActivationScript(), new SupplyCapScript());
        assertEq(pending.enactInProcess(list).length, 1, "the supply cap's motion only");
        assertEq(LidoLendMarketController(CONTROLLER).supplyCap(), 6_000 ether, "the supply cap");
    }

    /// @dev A script that pins its motion, enacted since, is left out.
    function test_pendingMotions_leavesOutPinnedNotInFlight() public {
        PendingMotions pending = _forkAfterActivation();
        SupplyCapScript supplyCap = new SupplyCapScript();
        uint256[] memory enacted = supplyCap.enactInProcess();
        vm.mockCall(address(supplyCap), abi.encodeCall(MotionBase.motionIds, ()), abi.encode(enacted));
        assertEq(pending.enactInProcess(_list(supplyCap, new FeeScript())).length, 1, "the fee's motion only");
    }

    /// @dev The set's new activations, which a test funds: its activation motions not in flight.
    function test_pendingMotions_newActivations_notInFlight() public {
        _fork(BEFORE_MOTION);
        ActivationParams[] memory activations = new PendingMotions().newActivations(_activationAndSupplyCap());
        assertEq(activations.length, 1, "the activation, not the supply cap");
        assertEq(
            abi.encode(activations[0]),
            abi.encode(new DeployWethWstethMainnet().recordedActivationParams()),
            "the WETH/wstETH activation"
        );

        _fork(MOTION_IN_FLIGHT);
        assertEq(new PendingMotions().newActivations(_activationAndSupplyCap()).length, 0, "motion 1225 in flight");
    }

    /// @dev Motion 1225 in flight, the script pinning another id.
    function testRevert_pendingMotions_pinnedOtherThanInFlight() public {
        _fork(MOTION_IN_FLIGHT);
        PendingMotions pending = new PendingMotions();
        uint256[] memory pinned = new uint256[](1);
        pinned[0] = MOTION_ID + 1;
        vm.mockCall(address(script), abi.encodeCall(MotionBase.motionIds, ()), abi.encode(pinned));
        MotionBase[] memory list = _list(new SupplyCapScript(), script);
        vm.expectRevert(
            abi.encodeWithSelector(
                PendingMotions.PendingScriptPinnedMotionDiffers.selector, 1, 0, MOTION_ID + 1, MOTION_ID
            )
        );
        pending.enactInProcess(list);
    }

    /// @dev `EasyTrackMotions.inFlight` of one activation in a call of its own, so that a test can expect its revert.
    function inFlightOf(ActivationParams memory params) external returns (uint256) {
        Motion[] memory motions = new Motion[](1);
        motions[0] = ActivateMarketMotions.motion(params);
        return EasyTrackMotions.inFlight(easyTrack, motions)[0];
    }

    /// @dev Mainnet with WETH/wstETH active: motion 1225 enacted.
    function _forkAfterActivation() internal returns (PendingMotions) {
        _fork(MOTION_IN_FLIGHT);
        script.enactInProcess();
        return new PendingMotions();
    }

    /// @dev The WETH/wstETH activation script, its pin removed, and a script without activations.
    function _activationAndSupplyCap() internal returns (MotionBase[] memory) {
        vm.mockCall(address(script), abi.encodeCall(MotionBase.motionIds, ()), abi.encode(new uint256[](0)));
        return _list(script, new SupplyCapScript());
    }

    function _list(MotionBase a, MotionBase b) internal pure returns (MotionBase[] memory list) {
        list = new MotionBase[](2);
        (list[0], list[1]) = (a, b);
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
