// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {DeployUsdcDejaaaHoodi} from "../../../deploy/hoodi/markets/DeployUsdcDejaaaHoodi.s.sol";
import {DeployUsdcDejtrsyHoodi} from "../../../deploy/hoodi/markets/DeployUsdcDejtrsyHoodi.s.sol";
import {ActivateMarketMotions} from "../../ActivateMarketMotions.sol";
import {Motion} from "../../EasyTrackMotions.sol";
import {MotionBase} from "../../MotionBase.s.sol";

/// @notice Activates the Hoodi USDC/deJAAA and USDC/deJTRSY markets with the choices of their deploy scripts: motions
///         476, 477.
contract ActivateUsdcDejaaaDejtrsyHoodi is MotionBase {
    function chainId() public pure override returns (uint256) {
        return 560048;
    }

    function motionIds() public pure override returns (uint256[] memory ids) {
        ids = new uint256[](2);
        ids[0] = 476;
        ids[1] = 477;
    }

    function _motions() internal override returns (Motion[] memory motions) {
        motions = new Motion[](2);
        motions[0] = ActivateMarketMotions.motion(new DeployUsdcDejaaaHoodi().recordedActivationParams());
        motions[1] = ActivateMarketMotions.motion(new DeployUsdcDejtrsyHoodi().recordedActivationParams());
    }
}
