// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {RecordedProtocol} from "../lib/RecordedProtocol.sol";
import {EasyTrackMotions, Motion} from "./EasyTrackMotions.sol";

/// @notice The motions of `LidoLendRiskStewardActions`: a market's risk stewards. The calldata is
///         `abi.encode(action, abi.encode(marketId, steward))`, with the factory's action numbers.
library RiskStewardActionsMotions {
    uint8 internal constant ADD_RISK_STEWARD = 0;
    uint8 internal constant REMOVE_RISK_STEWARD = 1;

    function addRiskSteward(bytes32 marketId, address steward) internal view returns (Motion memory) {
        return _motion(ADD_RISK_STEWARD, abi.encode(marketId, steward));
    }

    function removeRiskSteward(bytes32 marketId, address steward) internal view returns (Motion memory) {
        return _motion(REMOVE_RISK_STEWARD, abi.encode(marketId, steward));
    }

    /// @notice What a motion acts on: one steward of one market, whether it adds or removes it.
    function subjectOf(bytes memory motionCalldata) internal pure returns (bytes32) {
        (, bytes memory payload) = EasyTrackMotions.decodeAction(motionCalldata);
        return keccak256(payload);
    }

    function _motion(uint8 action, bytes memory payload) private view returns (Motion memory) {
        return EasyTrackMotions.actionMotion(
            RecordedProtocol.easyTrackFactories().riskStewardActions, action, payload, subjectOf
        );
    }
}
