// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {AdaptiveCurveParams} from "@lido-lend-irm/src/adaptive-curve-irm/interfaces/IAdaptiveCurveTypes.sol";
import {ILidoLend} from "@lido-lend/src/interfaces/ILidoLend.sol";
import {IMorpho, Id, Market as CoreMarket, MarketParams} from "@lido-lend/src/interfaces/IMorpho.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";

import {ILidoLendMarketController} from "../../src/interfaces/ILidoLendMarketController.sol";
import {ICentrifugeVault} from "../../src/oracle/CentrifugeNavOracle.sol";
import {IChainlinkAggregator, IRWADynamicOracle} from "../../src/oracle/UsdyStableOracle.sol";
import {IWstETH} from "../../src/oracle/WstEthRateOracle.sol";
import {CollateralActivationConfig} from "../../src/types/CollateralActivationTypes.sol";
import {SettlementConfig} from "../../src/types/SettlementTypes.sol";

import {ActivationMotions} from "../fork/helpers/ActivationMotions.sol";

import {Range, StateSpec} from "./StateSpec.sol";

/// @notice The views of the upstream CircuitBreaker, which builds with another compiler.
interface ICircuitBreakerViews {
    function ADMIN() external view returns (address);
    function MIN_PAUSE_DURATION() external view returns (uint256);
    function MAX_PAUSE_DURATION() external view returns (uint256);
    function MIN_HEARTBEAT_INTERVAL() external view returns (uint256);
    function MAX_HEARTBEAT_INTERVAL() external view returns (uint256);
    function pauseDuration() external view returns (uint256);
    function heartbeatInterval() external view returns (uint256);
    function heartbeatExpiry(address pauser) external view returns (uint256);
    function getPauser(address pausable) external view returns (address);
    function getPausables() external view returns (address[] memory);
    function getPausableCount(address pauser) external view returns (uint256);
    function isPauserLive(address pauser) external view returns (bool);
}

/// @notice The views of the IRM router and the adaptive curve IRM, whose own `Id` is a separate type.
interface IIrmRouterViews {
    function MORPHO() external view returns (address);
    function isInitialized() external view returns (bool);
    function manager() external view returns (address);
    function owner() external view returns (address);
    function marketIrm(Id id) external view returns (address);
    function borrowRateView(MarketParams memory marketParams, CoreMarket memory market) external view returns (uint256);
}

interface IAdaptiveCurveIrmViews {
    function ROUTER() external view returns (address);
    function manager() external view returns (address);
    function owner() external view returns (address);
    function marketCurveConfig(Id id) external view returns (address);
    function rateAtTarget(Id id) external view returns (int256);
    function borrowRateView(MarketParams memory marketParams, CoreMarket memory market) external view returns (uint256);
}

/// @notice The protocol's types in a state spec: one `expect` per contract type and struct its views return.
abstract contract LendStateSpec is StateSpec, ActivationMotions {
    function expect(function() external view returns (IMorpho) f, address expected) internal {
        string memory label = _call(f.address, f.selector);
        address actual = address(f());
        _check(actual == expected, label, _name(actual), _name(expected));
    }

    function expect(function() external view returns (ILidoLend) f, address expected) internal {
        string memory label = _call(f.address, f.selector);
        address actual = address(f());
        _check(actual == expected, label, _name(actual), _name(expected));
    }

    function expect(function() external view returns (ILidoLendMarketController) f, address expected) internal {
        string memory label = _call(f.address, f.selector);
        address actual = address(f());
        _check(actual == expected, label, _name(actual), _name(expected));
    }

    function expect(function() external view returns (IWstETH) f, address expected) internal {
        string memory label = _call(f.address, f.selector);
        address actual = address(f());
        _check(actual == expected, label, _name(actual), _name(expected));
    }

    function expect(function() external view returns (Id) f, Id expected) internal {
        string memory label = _call(f.address, f.selector);
        bytes32 actual = Id.unwrap(f());
        _check(actual == Id.unwrap(expected), label, vm.toString(actual), vm.toString(Id.unwrap(expected)));
    }

    function expect(function() external view returns (MarketParams memory) f, MarketParams memory expected) internal {
        string memory label = _call(f.address, f.selector);
        MarketParams memory actual = f();
        _check(_same(actual, expected), label, _str(actual), _str(expected));
    }

    function expect(
        function() external view returns (CollateralActivationConfig memory) f,
        CollateralActivationConfig memory expected
    ) internal {
        string memory label = _call(f.address, f.selector);
        CollateralActivationConfig memory actual = f();
        _check(_same(actual, expected), label, _str(actual), _str(expected));
    }

    function expect(function() external view returns (SettlementConfig memory) f, SettlementConfig memory expected)
        internal
    {
        string memory label = _call(f.address, f.selector);
        SettlementConfig memory actual = f();
        _check(_same(actual, expected), label, _str(actual), _str(expected));
    }

    function expect(
        function() external view returns (AdaptiveCurveParams memory) f,
        AdaptiveCurveParams memory expected
    ) internal {
        string memory label = _call(f.address, f.selector);
        AdaptiveCurveParams memory actual = f();
        _check(_same(actual, expected), label, _str(actual), _str(expected));
    }

    function expect(function() external view returns (IRWADynamicOracle) f, address expected) internal {
        string memory label = _call(f.address, f.selector);
        address actual = address(f());
        _check(actual == expected, label, _name(actual), _name(expected));
    }

    function expect(function() external view returns (IChainlinkAggregator) f, address expected) internal {
        string memory label = _call(f.address, f.selector);
        address actual = address(f());
        _check(actual == expected, label, _name(actual), _name(expected));
    }

    function expect(function() external view returns (ICentrifugeVault) f, address expected) internal {
        string memory label = _call(f.address, f.selector);
        address actual = address(f());
        _check(actual == expected, label, _name(actual), _name(expected));
    }

    // ---
    // VIEWS KEYED BY A MARKET OR A VAULT
    // ---

    function expect(function(Id) external view returns (bool) f, Id id, bool expected) internal {
        string memory label = _keyed(f.address, f.selector, _id(id));
        bool actual = f(id);
        _check(actual == expected, label, vm.toString(actual), vm.toString(expected));
    }

    function expect(function(Id) external view returns (address) f, Id id, address expected) internal {
        string memory label = _keyed(f.address, f.selector, _id(id));
        address actual = f(id);
        _check(actual == expected, label, _name(actual), _name(expected));
    }

    function expect(function(Id, address) external view returns (bool) f, Id id, address key, bool expected) internal {
        string memory label = _keyed(f.address, f.selector, string.concat(_id(id), ",", _name(key)));
        bool actual = f(id, key);
        _check(actual == expected, label, vm.toString(actual), vm.toString(expected));
    }

    function expect(function(Id) external view returns (address[] memory) f, Id id, address[] memory expected)
        internal
    {
        string memory label = _keyed(f.address, f.selector, _id(id));
        address[] memory actual = f(id);
        _check(keccak256(abi.encode(actual)) == keccak256(abi.encode(expected)), label, _list(actual), _list(expected));
    }

    /// @notice A market's params as the core's mapping returns them, field by field.
    function expect(
        function(Id) external view returns (address, address, address, address, uint256) f,
        Id id,
        MarketParams memory expected
    ) internal {
        string memory label = _keyed(f.address, f.selector, _id(id));
        MarketParams memory actual;
        (actual.loanToken, actual.collateralToken, actual.oracle, actual.irm, actual.lltv) = f(id);
        _check(_same(actual, expected), label, _str(actual), _str(expected));
    }

    /// @notice A market's six totals, each by its own matcher: `[moves(), …, exactly(0)]`.
    function expect(
        function(Id) external view returns (uint128, uint128, uint128, uint128, uint128, uint128) f,
        Id id,
        Range[6] memory expected
    ) internal {
        string memory label = _keyed(f.address, f.selector, _id(id));
        uint128[6] memory actual;
        (actual[0], actual[1], actual[2], actual[3], actual[4], actual[5]) = f(id);
        bool ok = true;
        string memory shown = "[";
        string memory described = "[";
        for (uint256 i; i < 6; ++i) {
            ok = ok && _in(actual[i], expected[i]);
            string memory sep = i == 0 ? "" : ", ";
            shown = string.concat(shown, sep, _shown(actual[i], expected[i]));
            described = string.concat(described, sep, _described(expected[i]));
        }
        _check(ok, label, string.concat(shown, "]"), string.concat(described, "]"));
    }

    function expect(function(IERC4626) external view returns (bool) f, address vault, bool expected) internal {
        string memory label = _keyed(f.address, f.selector, _name(vault));
        bool actual = f(IERC4626(vault));
        _check(actual == expected, label, vm.toString(actual), vm.toString(expected));
    }

    /// @notice ERC-165, AccessControl and AccessControlEnumerable.
    function _accessControlEnumerable(function(bytes4) external view returns (bool) supportsInterface) internal {
        expect(supportsInterface, 0x01ffc9a7, true);
        expect(supportsInterface, 0x7965db0b, true);
        expect(supportsInterface, 0x5a05180f, true);
    }

    function _id(Id id) private pure returns (string memory) {
        return vm.toString(Id.unwrap(id));
    }

    function _same(MarketParams memory a, MarketParams memory b) private pure returns (bool) {
        return keccak256(abi.encode(a)) == keccak256(abi.encode(b));
    }

    function _same(CollateralActivationConfig memory a, CollateralActivationConfig memory b)
        private
        pure
        returns (bool)
    {
        return keccak256(abi.encode(a)) == keccak256(abi.encode(b));
    }

    function _same(SettlementConfig memory a, SettlementConfig memory b) private pure returns (bool) {
        return keccak256(abi.encode(a)) == keccak256(abi.encode(b));
    }

    function _same(AdaptiveCurveParams memory a, AdaptiveCurveParams memory b) private pure returns (bool) {
        return keccak256(abi.encode(a)) == keccak256(abi.encode(b));
    }

    function _str(MarketParams memory p) private view returns (string memory) {
        return string.concat(
            "{loanToken: ",
            _name(p.loanToken),
            ", collateralToken: ",
            _name(p.collateralToken),
            ", oracle: ",
            _name(p.oracle),
            ", irm: ",
            _name(p.irm),
            ", lltv: ",
            vm.toString(p.lltv),
            "}"
        );
    }

    function _str(CollateralActivationConfig memory c) private pure returns (string memory) {
        string memory head = string.concat(
            "{minActivationDelay: ",
            vm.toString(c.minActivationDelay),
            ", maxActivationDelay: ",
            vm.toString(c.maxActivationDelay),
            ", maxDelayInflow: ",
            vm.toString(c.maxDelayInflow),
            ", minDepositAmount: ",
            vm.toString(c.minDepositAmount),
            ", activatingLockDuration: ",
            vm.toString(c.activatingLockDuration)
        );
        return string.concat(
            head,
            ", minActivationAmount: ",
            vm.toString(c.minActivationAmount),
            ", maxGuardiansQuorumDelay: ",
            vm.toString(c.maxGuardiansQuorumDelay),
            ", delayPerStrike: ",
            vm.toString(c.delayPerStrike),
            ", delayPerSuspect: ",
            vm.toString(c.delayPerSuspect),
            "}"
        );
    }

    function _str(SettlementConfig memory c) private pure returns (string memory) {
        return string.concat(
            "{sliceFloorBps: ",
            vm.toString(c.sliceFloorBps),
            ", sliceFloorAssets: ",
            vm.toString(c.sliceFloorAssets),
            ", fullCutBelowCollateral: ",
            vm.toString(c.fullCutBelowCollateral),
            ", ltvStepBps: ",
            vm.toString(c.ltvStepBps),
            "}"
        );
    }

    function _str(AdaptiveCurveParams memory p) private pure returns (string memory) {
        string memory head = string.concat(
            "{curveSteepness: ",
            vm.toString(p.curveSteepness),
            ", adjustmentSpeed: ",
            vm.toString(p.adjustmentSpeed),
            ", targetUtilization: ",
            vm.toString(p.targetUtilization),
            ", initialRateAtTarget: ",
            vm.toString(p.initialRateAtTarget)
        );
        return string.concat(
            head,
            ", minRateAtTarget: ",
            vm.toString(p.minRateAtTarget),
            ", maxRateAtTarget: ",
            vm.toString(p.maxRateAtTarget),
            ", maxBorrowRate: ",
            vm.toString(p.maxBorrowRate),
            "}"
        );
    }
}
