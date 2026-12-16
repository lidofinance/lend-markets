// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {RecordedProtocol} from "../lib/RecordedProtocol.sol";
import {Motion} from "./EasyTrackMotions.sol";

/// @notice The motions of `LidoLendApplyIrmConfig`: a new curve config for a market's adaptive curve IRM. The calldata
///         is `abi.encode(marketId, irmConfig)`.
library ApplyIrmConfigMotions {
    function applyIrmConfig(bytes32 marketId, address irmConfig) internal view returns (Motion memory) {
        return Motion({
            factory: RecordedProtocol.easyTrackFactories().applyIrmConfig,
            motionCalldata: abi.encode(marketId, irmConfig),
            subjectOf: subjectOf
        });
    }

    /// @notice What a motion acts on: the market whose curve config it sets.
    function subjectOf(bytes memory motionCalldata) internal pure returns (bytes32) {
        (bytes32 marketId,) = abi.decode(motionCalldata, (bytes32, address));
        return marketId;
    }
}
