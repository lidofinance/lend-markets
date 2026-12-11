// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {CollateralActivationConfig} from "../../src/types/CollateralActivationTypes.sol";
import {SettlementConfig} from "../../src/types/SettlementTypes.sol";
import {RecordedProtocol} from "../lib/RecordedProtocol.sol";
import {EasyTrackMotions, Motion} from "./EasyTrackMotions.sol";

/// @notice The motions of `LidoLendMarketManagerActions`: a market's instant-activation callers, collateral activation
///         and settlement configs, supply cap and fee, and unfreezes. The calldata is `abi.encode(action, payload)`,
///         with the factory's action numbers.
library MarketManagerActionsMotions {
    uint8 internal constant SET_INSTANT_ACTIVATION = 0;
    uint8 internal constant SET_COLLATERAL_ACTIVATION_CONFIG = 1;
    uint8 internal constant SET_SETTLEMENT_CONFIG = 2;
    uint8 internal constant SET_SUPPLY_CAP = 3;
    uint8 internal constant UNFREEZE_MARKETS = 4;
    uint8 internal constant SET_FEE = 5;

    function setInstantActivation(bytes32 marketId, address caller, bool enabled)
        internal
        view
        returns (Motion memory)
    {
        return _motion(SET_INSTANT_ACTIVATION, abi.encode(marketId, caller, enabled));
    }

    function setCollateralActivationConfig(bytes32 marketId, CollateralActivationConfig memory config)
        internal
        view
        returns (Motion memory)
    {
        return _motion(SET_COLLATERAL_ACTIVATION_CONFIG, abi.encode(marketId, config));
    }

    function setSettlementConfig(bytes32 marketId, SettlementConfig memory config)
        internal
        view
        returns (Motion memory)
    {
        return _motion(SET_SETTLEMENT_CONFIG, abi.encode(marketId, config));
    }

    function setSupplyCap(bytes32 marketId, uint256 newCap) internal view returns (Motion memory) {
        return _motion(SET_SUPPLY_CAP, abi.encode(marketId, newCap));
    }

    function unfreezeMarkets(bytes32[] memory marketIds) internal view returns (Motion memory) {
        return _motion(UNFREEZE_MARKETS, abi.encode(marketIds));
    }

    function setFee(bytes32 marketId, uint256 newFee) internal view returns (Motion memory) {
        return _motion(SET_FEE, abi.encode(marketId, newFee));
    }

    /// @notice What a motion acts on: one setting of one market, with an instant-activation caller as its own
    ///         setting, and the exact markets for an unfreeze.
    function subjectOf(bytes memory motionCalldata) internal pure returns (bytes32) {
        (uint8 action, bytes memory payload) = EasyTrackMotions.decodeAction(motionCalldata);
        if (action == UNFREEZE_MARKETS) return keccak256(motionCalldata);
        if (action == SET_INSTANT_ACTIVATION) {
            (bytes32 market, address caller) = abi.decode(payload, (bytes32, address));
            return keccak256(abi.encode(action, market, caller));
        }
        bytes32 marketId = abi.decode(payload, (bytes32));
        return keccak256(abi.encode(action, marketId));
    }

    function _motion(uint8 action, bytes memory payload) private view returns (Motion memory) {
        return EasyTrackMotions.actionMotion(
            RecordedProtocol.easyTrackFactories().marketManagerActions, action, payload, subjectOf
        );
    }
}
