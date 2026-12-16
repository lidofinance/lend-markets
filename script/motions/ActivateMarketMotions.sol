// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {ActivationParams} from "../deploy/DeployMarketBase.s.sol";
import {RecordedProtocol} from "../lib/RecordedProtocol.sol";
import {Motion} from "./EasyTrackMotions.sol";

/// @notice The motions of `LidoLendActivateMarket`: the calldata is `abi.encode` of the market's activation params,
///         which its deploy script gives, and the subject is the market it creates.
library ActivateMarketMotions {
    /// @notice The activation motion of the market that `params` activates, on the chain in use.
    function motion(ActivationParams memory params) internal view returns (Motion memory) {
        return Motion({
            factory: RecordedProtocol.activateMarketFactory(), motionCalldata: abi.encode(params), subjectOf: subjectOf
        });
    }

    /// @notice The market that an activation motion's calldata creates.
    function subjectOf(bytes memory motionCalldata) internal pure returns (bytes32) {
        return keccak256(abi.encode(abi.decode(motionCalldata, (ActivationParams)).marketParams));
    }
}
