// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {DeployUsdcDejaaaMainnet} from "../../../deploy/mainnet/markets/DeployUsdcDejaaaMainnet.s.sol";
import {DeployUsdcDejtrsyMainnet} from "../../../deploy/mainnet/markets/DeployUsdcDejtrsyMainnet.s.sol";
import {ActivateMarketMotions} from "../../ActivateMarketMotions.sol";
import {Motion} from "../../EasyTrackMotions.sol";
import {MotionBase} from "../../MotionBase.s.sol";

/// @notice Activates the mainnet USDC/deJAAA and USDC/deJTRSY markets with the choices of their deploy scripts.
contract ActivateUsdcDejaaaDejtrsyMainnet is MotionBase {
    function chainId() public pure override returns (uint256) {
        return 1;
    }

    function _motions() internal override returns (Motion[] memory motions) {
        motions = new Motion[](2);
        motions[0] = ActivateMarketMotions.motion(new DeployUsdcDejaaaMainnet().recordedActivationParams());
        motions[1] = ActivateMarketMotions.motion(new DeployUsdcDejtrsyMainnet().recordedActivationParams());
    }
}
