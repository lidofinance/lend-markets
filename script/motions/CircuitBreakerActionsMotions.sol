// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {RecordedProtocol} from "../lib/RecordedProtocol.sol";
import {EasyTrackMotions, Motion} from "./EasyTrackMotions.sol";

/// @notice The motions of `LidoLendCircuitBreakerActions`: a market's pauser, and the CircuitBreaker's pause duration
///         and heartbeat interval. The calldata is `abi.encode(action, payload)`, with the factory's action numbers.
library CircuitBreakerActionsMotions {
    uint8 internal constant REGISTER_PAUSER = 0;
    uint8 internal constant SET_PAUSE_DURATION = 1;
    uint8 internal constant SET_HEARTBEAT_INTERVAL = 2;

    /// @notice Registers `pauser` for the market's controller; zero unregisters the current one.
    function registerPauser(bytes32 marketId, address pauser) internal view returns (Motion memory) {
        return _motion(REGISTER_PAUSER, abi.encode(marketId, pauser));
    }

    function setPauseDuration(uint256 duration) internal view returns (Motion memory) {
        return _motion(SET_PAUSE_DURATION, abi.encode(duration));
    }

    function setHeartbeatInterval(uint256 interval) internal view returns (Motion memory) {
        return _motion(SET_HEARTBEAT_INTERVAL, abi.encode(interval));
    }

    /// @notice What a motion acts on: a market's pauser, or one setting of the CircuitBreaker.
    function subjectOf(bytes memory motionCalldata) internal pure returns (bytes32) {
        (uint8 action, bytes memory payload) = EasyTrackMotions.decodeAction(motionCalldata);
        if (action == REGISTER_PAUSER) return keccak256(abi.encode(action, abi.decode(payload, (bytes32))));
        return keccak256(abi.encode(action));
    }

    function _motion(uint8 action, bytes memory payload) private view returns (Motion memory) {
        return EasyTrackMotions.actionMotion(
            RecordedProtocol.easyTrackFactories().circuitBreakerActions, action, payload, subjectOf
        );
    }
}
