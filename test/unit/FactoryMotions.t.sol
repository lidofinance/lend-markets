// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {Test} from "forge-std/Test.sol";

import {MarketParams} from "@lido-lend/src/interfaces/IMorpho.sol";

import {RecordedProtocol} from "../../script/lib/RecordedProtocol.sol";
import {ApplyIrmConfigMotions} from "../../script/motions/ApplyIrmConfigMotions.sol";
import {CircuitBreakerActionsMotions} from "../../script/motions/CircuitBreakerActionsMotions.sol";
import {Motion} from "../../script/motions/EasyTrackMotions.sol";
import {ExitBookActionsMotions} from "../../script/motions/ExitBookActionsMotions.sol";
import {GuardianActionsMotions} from "../../script/motions/GuardianActionsMotions.sol";
import {MarketManagerActionsMotions} from "../../script/motions/MarketManagerActionsMotions.sol";
import {RiskStewardActionsMotions} from "../../script/motions/RiskStewardActionsMotions.sol";

/// @notice What each factory motion library counts as one subject, so that a motion in flight for it with other
///         calldata stops a run, and which factory each library's motions go to. On chain 1, the mainnet records.
contract FactoryMotionsTest is Test {
    bytes32 internal constant MARKET = bytes32(uint256(1));
    bytes32 internal constant OTHER_MARKET = bytes32(uint256(2));
    address internal constant A = address(0xA);
    address internal constant B = address(0xB);

    function setUp() public {
        vm.chainId(1);
    }

    function test_guardianActions_subjects() public view {
        _same(
            GuardianActionsMotions.replaceGuardian(MARKET, A, B),
            GuardianActionsMotions.replaceGuardian(MARKET, A, address(0xC)),
            "one guardian's replacement"
        );
        _same(
            GuardianActionsMotions.addGuardian(MARKET, A, 1),
            GuardianActionsMotions.removeGuardian(MARKET, A, 1),
            "one guardian"
        );
        _other(
            GuardianActionsMotions.replaceGuardian(MARKET, A, B),
            GuardianActionsMotions.replaceGuardian(MARKET, B, A),
            "two guardians"
        );
        _same(
            GuardianActionsMotions.setGuardiansQuorum(MARKET, 2),
            GuardianActionsMotions.setGuardiansQuorum(MARKET, 3),
            "one market's quorum"
        );
        _other(
            GuardianActionsMotions.setGuardiansQuorum(MARKET, 2),
            GuardianActionsMotions.setSuspectWindow(MARKET, 2),
            "the quorum and the suspect window"
        );
        _factory(
            GuardianActionsMotions.setSuspectWindow(MARKET, 1 days),
            RecordedProtocol.easyTrackFactories().guardianActions
        );
    }

    function test_marketManagerActions_subjects() public view {
        _same(
            MarketManagerActionsMotions.setFee(MARKET, 1),
            MarketManagerActionsMotions.setFee(MARKET, 2),
            "one market's fee"
        );
        _other(
            MarketManagerActionsMotions.setFee(MARKET, 1),
            MarketManagerActionsMotions.setFee(OTHER_MARKET, 1),
            "two markets"
        );
        _other(
            MarketManagerActionsMotions.setFee(MARKET, 1),
            MarketManagerActionsMotions.setSupplyCap(MARKET, 1),
            "two settings"
        );
        _other(
            MarketManagerActionsMotions.setInstantActivation(MARKET, A, true),
            MarketManagerActionsMotions.setInstantActivation(MARKET, B, true),
            "two callers"
        );
        _factory(
            MarketManagerActionsMotions.setFee(MARKET, 1), RecordedProtocol.easyTrackFactories().marketManagerActions
        );
    }

    function test_circuitBreakerActions_subjects() public view {
        _same(
            CircuitBreakerActionsMotions.registerPauser(MARKET, A),
            CircuitBreakerActionsMotions.registerPauser(MARKET, B),
            "one market's pauser"
        );
        _other(
            CircuitBreakerActionsMotions.setPauseDuration(1 days),
            CircuitBreakerActionsMotions.setHeartbeatInterval(1 days),
            "two settings"
        );
        _factory(
            CircuitBreakerActionsMotions.setPauseDuration(1 days),
            RecordedProtocol.easyTrackFactories().circuitBreakerActions
        );
    }

    function test_riskStewardActions_subjects() public view {
        _same(
            RiskStewardActionsMotions.addRiskSteward(MARKET, A),
            RiskStewardActionsMotions.removeRiskSteward(MARKET, A),
            "one steward"
        );
        _other(
            RiskStewardActionsMotions.addRiskSteward(MARKET, A),
            RiskStewardActionsMotions.addRiskSteward(MARKET, B),
            "two stewards"
        );
        _factory(
            RiskStewardActionsMotions.addRiskSteward(MARKET, A),
            RecordedProtocol.easyTrackFactories().riskStewardActions
        );
    }

    function test_applyIrmConfig_subjects() public view {
        _same(
            ApplyIrmConfigMotions.applyIrmConfig(MARKET, A),
            ApplyIrmConfigMotions.applyIrmConfig(MARKET, B),
            "one market"
        );
        _other(
            ApplyIrmConfigMotions.applyIrmConfig(MARKET, A),
            ApplyIrmConfigMotions.applyIrmConfig(OTHER_MARKET, A),
            "two markets"
        );
        _factory(ApplyIrmConfigMotions.applyIrmConfig(MARKET, A), RecordedProtocol.easyTrackFactories().applyIrmConfig);
    }

    function test_exitBookActions_subjects() public view {
        address[] memory one = new address[](1);
        one[0] = A;
        address[] memory other = new address[](1);
        other[0] = B;
        MarketParams[] memory markets = new MarketParams[](1);
        markets[0].loanToken = A;
        _same(
            ExitBookActionsMotions.setErc4626ExitBookAllowed(one, true),
            ExitBookActionsMotions.setErc4626ExitBookAllowed(one, false),
            "one list of vaults, allowed or disallowed"
        );
        _same(
            ExitBookActionsMotions.setMorphoExitBookAllowed(markets, true),
            ExitBookActionsMotions.setMorphoExitBookAllowed(markets, false),
            "one list of markets, allowed or disallowed"
        );
        _other(
            ExitBookActionsMotions.setErc4626ExitBookAllowed(one, true),
            ExitBookActionsMotions.setErc4626ExitBookAllowed(other, true),
            "two lists"
        );
        _factory(
            ExitBookActionsMotions.setErc4626ExitBookAllowed(one, true),
            RecordedProtocol.easyTrackFactories().exitBookActions
        );
    }

    function _same(Motion memory a, Motion memory b, string memory what) private pure {
        assertEq(a.subjectOf(a.motionCalldata), b.subjectOf(b.motionCalldata), what);
    }

    function _other(Motion memory a, Motion memory b, string memory what) private pure {
        assertTrue(a.subjectOf(a.motionCalldata) != b.subjectOf(b.motionCalldata), what);
    }

    function _factory(Motion memory m, address factory) private pure {
        assertEq(m.factory, factory, "the library's factory");
    }
}
