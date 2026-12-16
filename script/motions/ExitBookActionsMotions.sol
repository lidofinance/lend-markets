// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {MarketParams} from "@lido-lend/src/interfaces/IMorpho.sol";

import {RecordedProtocol} from "../lib/RecordedProtocol.sol";
import {EasyTrackMotions, Motion} from "./EasyTrackMotions.sol";

/// @notice The motions of `LidoLendExitBookActions`: the markets and vaults the exit books allow. The calldata is
///         `abi.encode(action, payload)`, with the factory's action numbers. The factory checks at creation that each
///         market exists, so allowing a market goes in a motion after the market's activation.
library ExitBookActionsMotions {
    uint8 internal constant SET_MORPHO_EXIT_BOOK_ALLOWED = 0;
    uint8 internal constant SET_ERC4626_EXIT_BOOK_ALLOWED = 1;

    function setMorphoExitBookAllowed(MarketParams[] memory markets, bool allowed)
        internal
        view
        returns (Motion memory)
    {
        return _motion(SET_MORPHO_EXIT_BOOK_ALLOWED, abi.encode(markets, allowed));
    }

    function setErc4626ExitBookAllowed(address[] memory vaults, bool allowed) internal view returns (Motion memory) {
        return _motion(SET_ERC4626_EXIT_BOOK_ALLOWED, abi.encode(vaults, allowed));
    }

    /// @notice What a motion acts on: its exact list for its book, whether it allows or disallows the list.
    function subjectOf(bytes memory motionCalldata) internal pure returns (bytes32) {
        (uint8 action, bytes memory payload) = EasyTrackMotions.decodeAction(motionCalldata);
        if (action == SET_MORPHO_EXIT_BOOK_ALLOWED) {
            (MarketParams[] memory markets,) = abi.decode(payload, (MarketParams[], bool));
            return keccak256(abi.encode(action, markets));
        }
        (address[] memory vaults,) = abi.decode(payload, (address[], bool));
        return keccak256(abi.encode(action, vaults));
    }

    function _motion(uint8 action, bytes memory payload) private view returns (Motion memory) {
        return EasyTrackMotions.actionMotion(
            RecordedProtocol.easyTrackFactories().exitBookActions, action, payload, subjectOf
        );
    }
}
