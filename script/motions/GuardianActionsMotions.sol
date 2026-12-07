// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {RecordedProtocol} from "../lib/RecordedProtocol.sol";
import {EasyTrackMotions, Motion} from "./EasyTrackMotions.sol";

/// @notice The motions of `LidoLendGuardianActions`: a market's guardian set, quorum and suspect window, and unbans.
///         The calldata is `abi.encode(action, payload)`, with the factory's action numbers.
library GuardianActionsMotions {
    uint8 internal constant ADD_GUARDIAN = 0;
    uint8 internal constant REMOVE_GUARDIAN = 1;
    uint8 internal constant REPLACE_GUARDIAN = 2;
    uint8 internal constant SET_GUARDIANS_QUORUM = 3;
    uint8 internal constant SET_SUSPECT_WINDOW = 4;
    uint8 internal constant UNBAN_ACCOUNTS = 5;

    /// @notice An account to unban on the markets `marketIds`.
    struct UnbanRequest {
        address account;
        bytes32[] marketIds;
    }

    function addGuardian(bytes32 marketId, address guardian, uint256 newQuorum) internal view returns (Motion memory) {
        return _motion(ADD_GUARDIAN, abi.encode(marketId, guardian, newQuorum));
    }

    function removeGuardian(bytes32 marketId, address guardian, uint256 newQuorum)
        internal
        view
        returns (Motion memory)
    {
        return _motion(REMOVE_GUARDIAN, abi.encode(marketId, guardian, newQuorum));
    }

    function replaceGuardian(bytes32 marketId, address oldGuardian, address newGuardian)
        internal
        view
        returns (Motion memory)
    {
        return _motion(REPLACE_GUARDIAN, abi.encode(marketId, oldGuardian, newGuardian));
    }

    function setGuardiansQuorum(bytes32 marketId, uint256 newQuorum) internal view returns (Motion memory) {
        return _motion(SET_GUARDIANS_QUORUM, abi.encode(marketId, newQuorum));
    }

    function setSuspectWindow(bytes32 marketId, uint256 newSuspectWindow) internal view returns (Motion memory) {
        return _motion(SET_SUSPECT_WINDOW, abi.encode(marketId, newSuspectWindow));
    }

    function unbanAccounts(UnbanRequest[] memory requests) internal view returns (Motion memory) {
        return _motion(UNBAN_ACCOUNTS, abi.encode(requests));
    }

    /// @notice What a motion acts on: a guardian of a market for adding, removing and replacing it, a market's
    ///         setting for the quorum and the suspect window, and the exact requests for an unban. A subject is per
    ///         market id, so it misses overlaps in the registry: markets that share one, the quorum that adding and
    ///         removing a guardian also set, and the new guardian of a replacement.
    function subjectOf(bytes memory motionCalldata) internal pure returns (bytes32) {
        (uint8 action, bytes memory payload) = EasyTrackMotions.decodeAction(motionCalldata);
        if (action == UNBAN_ACCOUNTS) return keccak256(motionCalldata);
        if (action == SET_GUARDIANS_QUORUM || action == SET_SUSPECT_WINDOW) {
            (bytes32 marketId,) = abi.decode(payload, (bytes32, uint256));
            return keccak256(abi.encode(action, marketId));
        }
        (bytes32 market, address guardian,) = abi.decode(payload, (bytes32, address, uint256));
        return keccak256(abi.encode("guardian", market, guardian));
    }

    function _motion(uint8 action, bytes memory payload) private view returns (Motion memory) {
        return EasyTrackMotions.actionMotion(
            RecordedProtocol.easyTrackFactories().guardianActions, action, payload, subjectOf
        );
    }
}
