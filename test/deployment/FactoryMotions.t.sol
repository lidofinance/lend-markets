// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {Test} from "forge-std/Test.sol";

import {ILidoLend} from "@lido-lend/src/interfaces/ILidoLend.sol";
import {Id, IMorphoBase, MarketParams} from "@lido-lend/src/interfaces/IMorpho.sol";

import {LidoLendMarketController} from "../../src/controllers/LidoLendMarketController.sol";
import {IErc4626ExitBook} from "../../src/interfaces/IErc4626ExitBook.sol";
import {IGuardianSignals} from "../../src/interfaces/IGuardianSignals.sol";
import {ILidoLendOwner} from "../../src/interfaces/ILidoLendOwner.sol";
import {IMorphoExitBook} from "../../src/interfaces/IMorphoExitBook.sol";
import {IRiskStewardDashboard} from "../../src/interfaces/IRiskStewardDashboard.sol";
import {CollateralActivationConfig} from "../../src/types/CollateralActivationTypes.sol";
import {SettlementConfig} from "../../src/types/SettlementTypes.sol";
import {DeployExitBooksMainnet} from "../../script/deploy/mainnet/DeployExitBooksMainnet.s.sol";
import {DeployWethWstethMainnet} from "../../script/deploy/mainnet/markets/DeployWethWstethMainnet.s.sol";
import {ExitBookAddresses, ProtocolAddresses} from "../../script/lib/ProtocolDeployer.sol";
import {RecordedProtocol} from "../../script/lib/RecordedProtocol.sol";
import {ApplyIrmConfigMotions} from "../../script/motions/ApplyIrmConfigMotions.sol";
import {CircuitBreakerActionsMotions} from "../../script/motions/CircuitBreakerActionsMotions.sol";
import {
    EasyTrackMotions,
    IEasyTrack,
    IEVMScriptExecutor,
    IEVMScriptFactory,
    Motion
} from "../../script/motions/EasyTrackMotions.sol";
import {ExitBookActionsMotions} from "../../script/motions/ExitBookActionsMotions.sol";
import {GuardianActionsMotions} from "../../script/motions/GuardianActionsMotions.sol";
import {MarketManagerActionsMotions} from "../../script/motions/MarketManagerActionsMotions.sol";
import {RiskStewardActionsMotions} from "../../script/motions/RiskStewardActionsMotions.sol";
import {
    ActivateWethWstethMainnet
} from "../../script/motions/mainnet/enacted/2026_11_27_ActivateWethWstethMainnet.s.sol";

/// @dev The CircuitBreaker calls of its Easy Track factory, and its read of a pausable contract's pauser.
interface ICircuitBreaker {
    function registerPauser(address pausable, address newPauser) external;
    function setPauseDuration(uint256 newPauseDuration) external;
    function setHeartbeatInterval(uint256 newHeartbeatInterval) external;
    function getPauser(address pausable) external view returns (address);
}

/// @notice Each factory motion library against its factory on mainnet, over the WETH/wstETH market that motion 1225
///         activates: every action's calldata is one its factory builds that action's EVMScript from, and motions of
///         four factories enacted as one set change what they name.
contract FactoryMotionsTest is Test {
    /// @dev A block in motion 1225's objection window; the setup enacts the motion.
    uint256 internal constant MOTION_IN_FLIGHT = 26512700;
    bytes32 internal constant MARKET = 0xe4af8961b4e5a779b85d8c461be1007e4b78a7933976e0a5f23121682020de29;
    address internal constant CONTROLLER = 0xCF1B266d320CA9c0d4e13eF2C46465962F040e88;
    address internal constant VAULT = 0xd8765FA896be3D30A49B9a7d95453E34E2c7A056;
    address internal constant GUARDIAN_SIGNALS = 0xc8a8CBBF4c55980F85332fD8470DF0fC52d690aC;
    /// @dev The market's guardian and risk steward, as motion 1225 and its deploy script set them.
    address internal constant GUARDIAN = 0x1011E8a0668da8bbED925cB5A6DA5aa128C2BB5E;

    ProtocolAddresses internal protocol;
    ExitBookAddresses internal books;
    IEasyTrack internal easyTrack;
    address internal trustedCaller;

    function setUp() public {
        vm.createSelectFork(vm.envString("RPC_URL"), MOTION_IN_FLIGHT);
        new ActivateWethWstethMainnet().enactInProcess();
        protocol = RecordedProtocol.current();
        books = new DeployExitBooksMainnet().getOrDeploy(protocol);
        easyTrack = IEasyTrack(IEVMScriptExecutor(protocol.executor).easyTrack());
        trustedCaller = IEVMScriptFactory(RecordedProtocol.easyTrackFactories().guardianActions).trustedCaller();
    }

    // ---
    // EACH ACTION'S CALLDATA BUILDS ITS FACTORY'S EVMSCRIPT OF THAT ACTION
    // ---

    function test_guardianActions_factoryBuildsEachAction() public {
        GuardianActionsMotions.UnbanRequest[] memory unbans = new GuardianActionsMotions.UnbanRequest[](1);
        unbans[0] = GuardianActionsMotions.UnbanRequest({account: makeAddr("unbanned"), marketIds: _markets()});
        address owner = protocol.ownerFacade;
        _assertScriptCalls(
            GuardianActionsMotions.addGuardian(MARKET, makeAddr("guardian.new"), 1),
            owner,
            ILidoLendOwner.addGuardian.selector
        );
        _assertScriptCalls(
            GuardianActionsMotions.replaceGuardian(MARKET, GUARDIAN, makeAddr("guardian.new")),
            owner,
            ILidoLendOwner.replaceGuardian.selector
        );
        _assertScriptCalls(
            GuardianActionsMotions.setSuspectWindow(MARKET, 2 days),
            owner,
            ILidoLendOwner.setGuardiansSuspectWindow.selector
        );
        _assertScriptCalls(
            GuardianActionsMotions.unbanAccounts(unbans), owner, ILidoLendOwner.unbanGuardianSignals.selector
        );
        // Removing a guardian and raising the quorum need a second guardian first.
        Motion[] memory add = new Motion[](1);
        add[0] = GuardianActionsMotions.addGuardian(MARKET, makeAddr("guardian.second"), 1);
        EasyTrackMotions.enactInProcess(easyTrack, add);
        _assertScriptCalls(
            GuardianActionsMotions.removeGuardian(MARKET, makeAddr("guardian.second"), 1),
            owner,
            ILidoLendOwner.removeGuardian.selector
        );
        _assertScriptCalls(
            GuardianActionsMotions.setGuardiansQuorum(MARKET, 2), owner, ILidoLendOwner.setGuardiansQuorum.selector
        );
    }

    function test_marketManagerActions_factoryBuildsEachAction() public {
        DeployWethWstethMainnet market = new DeployWethWstethMainnet();
        CollateralActivationConfig memory activation = market.getDeployConfig().market.activationConfig;
        activation.minDepositAmount += 1;
        SettlementConfig memory settlement = market.getDeployConfig().market.settlementConfig;
        settlement.ltvStepBps += 1;
        address owner = protocol.ownerFacade;
        _assertScriptCalls(
            MarketManagerActionsMotions.setInstantActivation(MARKET, makeAddr("instant"), true),
            owner,
            ILidoLendOwner.setInstantActivation.selector
        );
        _assertScriptCalls(
            MarketManagerActionsMotions.setCollateralActivationConfig(MARKET, activation),
            owner,
            ILidoLendOwner.setMarketCollateralActivationConfig.selector
        );
        _assertScriptCalls(
            MarketManagerActionsMotions.setSettlementConfig(MARKET, settlement),
            owner,
            ILidoLendOwner.setMarketSettlementConfig.selector
        );
        _assertScriptCalls(
            MarketManagerActionsMotions.setSupplyCap(MARKET, 6_000 ether),
            owner,
            ILidoLendOwner.setMarketSupplyCap.selector
        );
        _assertScriptCalls(
            MarketManagerActionsMotions.unfreezeMarkets(_markets()), owner, ILidoLendOwner.unfreezeMarket.selector
        );
        _assertScriptCalls(MarketManagerActionsMotions.setFee(MARKET, 0.05e18), owner, ILidoLendOwner.setFee.selector);
    }

    function test_circuitBreakerActions_factoryBuildsEachAction() public {
        address breaker = protocol.circuitBreaker;
        _assertScriptCalls(
            CircuitBreakerActionsMotions.registerPauser(MARKET, makeAddr("pauser.new")),
            breaker,
            ICircuitBreaker.registerPauser.selector
        );
        _assertScriptCalls(
            CircuitBreakerActionsMotions.setPauseDuration(14 days), breaker, ICircuitBreaker.setPauseDuration.selector
        );
        _assertScriptCalls(
            CircuitBreakerActionsMotions.setHeartbeatInterval(720 days),
            breaker,
            ICircuitBreaker.setHeartbeatInterval.selector
        );
    }

    function test_riskStewardActions_factoryBuildsEachAction() public {
        _assertScriptCalls(
            RiskStewardActionsMotions.addRiskSteward(MARKET, makeAddr("steward.new")),
            protocol.dashboard,
            IRiskStewardDashboard.addMarketSteward.selector
        );
        _assertScriptCalls(
            RiskStewardActionsMotions.removeRiskSteward(MARKET, GUARDIAN),
            protocol.dashboard,
            IRiskStewardDashboard.removeMarketSteward.selector
        );
    }

    function test_applyIrmConfig_factoryBuildsTheAction() public {
        _assertScriptCalls(
            ApplyIrmConfigMotions.applyIrmConfig(MARKET, 0x6076f89f5Cd68c526C73eA1F730d9ce8f05301a6),
            protocol.core,
            IMorphoBase.accrueInterest.selector
        );
    }

    /// @dev Easy Track does not register this factory yet; its EVMScript is checked, its motions cannot run.
    function test_exitBookActions_factoryBuildsEachAction() public {
        MarketParams[] memory markets = new MarketParams[](1);
        markets[0] = ILidoLend(protocol.core).idToMarketParams(Id.wrap(MARKET));
        address[] memory vaults = new address[](1);
        vaults[0] = VAULT;
        _assertScriptCalls(
            ExitBookActionsMotions.setMorphoExitBookAllowed(markets, true),
            books.morpho,
            IMorphoExitBook.setMarketAllowed.selector
        );
        _assertScriptCalls(
            ExitBookActionsMotions.setErc4626ExitBookAllowed(vaults, true),
            books.erc4626,
            IErc4626ExitBook.setVaultAllowed.selector
        );
    }

    // ---
    // MOTIONS OF SEVERAL FACTORIES IN ONE SET
    // ---

    function test_enactInProcess_motionsOfFourFactories() public {
        address newGuardian = makeAddr("guardian.replacement");
        address steward = makeAddr("steward.added");
        address pauser = makeAddr("pauser.registered");
        Motion[] memory motions = new Motion[](5);
        motions[0] = MarketManagerActionsMotions.setFee(MARKET, 0.05e18);
        motions[1] = MarketManagerActionsMotions.setSupplyCap(MARKET, 6_000 ether);
        motions[2] = RiskStewardActionsMotions.addRiskSteward(MARKET, steward);
        motions[3] = CircuitBreakerActionsMotions.registerPauser(MARKET, pauser);
        motions[4] = GuardianActionsMotions.replaceGuardian(MARKET, GUARDIAN, newGuardian);

        EasyTrackMotions.enactInProcess(easyTrack, motions);

        assertEq(ILidoLend(protocol.core).market(Id.wrap(MARKET)).fee, 0.05e18, "the fee");
        assertEq(LidoLendMarketController(CONTROLLER).supplyCap(), 6_000 ether, "the supply cap");
        assertTrue(IRiskStewardDashboard(protocol.dashboard).isMarketSteward(Id.wrap(MARKET), steward), "the steward");
        assertEq(ICircuitBreaker(protocol.circuitBreaker).getPauser(CONTROLLER), pauser, "the pauser");
        assertTrue(IGuardianSignals(GUARDIAN_SIGNALS).isGuardian(newGuardian), "the new guardian");
        assertFalse(IGuardianSignals(GUARDIAN_SIGNALS).isGuardian(GUARDIAN), "the old guardian");
    }

    /// @dev The factory builds an EVMScript of the motion's calldata that calls `selector` on `to`.
    function _assertScriptCalls(Motion memory m, address to, bytes4 selector) internal view {
        bytes memory evmScript = IEVMScriptFactory(m.factory).createEVMScript(trustedCaller, m.motionCalldata);
        assertTrue(_calls(evmScript, to, selector), "the factory's EVMScript makes the action's call");
    }

    /// @dev Whether an EVMScript calls `selector` on `to`. An EVMScript is its spec id (4 bytes), then per call its
    ///      target (20 bytes), its calldata's length (4 bytes) and its calldata.
    function _calls(bytes memory evmScript, address to, bytes4 selector) internal pure returns (bool) {
        for (uint256 offset = 4; offset < evmScript.length;) {
            address target;
            uint256 length;
            bytes4 called;
            assembly ("memory-safe") {
                let entry := add(add(evmScript, 32), offset)
                target := shr(96, mload(entry))
                length := shr(224, mload(add(entry, 20)))
                called := and(mload(add(entry, 24)), shl(224, 0xffffffff))
            }
            if (target == to && called == selector) return true;
            offset += 24 + length;
        }
        return false;
    }

    function _markets() internal pure returns (bytes32[] memory markets) {
        markets = new bytes32[](1);
        markets[0] = MARKET;
    }
}
