// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {DeployWethWstethMainnet} from "../../../deploy/mainnet/markets/DeployWethWstethMainnet.s.sol";
import {ActivateMarketMotions} from "../../ActivateMarketMotions.sol";
import {Motion} from "../../EasyTrackMotions.sol";
import {MotionBase} from "../../MotionBase.s.sol";

/// @notice Activates the mainnet WETH/wstETH market with the choices of its deploy script: motion 1225.
contract ActivateWethWstethMainnet is MotionBase {
    function chainId() public pure override returns (uint256) {
        return 1;
    }

    function motionIds() public pure override returns (uint256[] memory ids) {
        ids = new uint256[](1);
        ids[0] = 1225;
    }

    function _motions() internal override returns (Motion[] memory motions) {
        motions = new Motion[](1);
        motions[0] = ActivateMarketMotions.motion(new DeployWethWstethMainnet().recordedActivationParams());
    }
}
