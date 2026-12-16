// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {CollateralActivationConfig} from "../../../../src/types/CollateralActivationTypes.sol";
import {DeployUsdcDejaaaMainnet} from "../../../deploy/mainnet/markets/DeployUsdcDejaaaMainnet.s.sol";
import {DeployUsdcDejtrsyMainnet} from "../../../deploy/mainnet/markets/DeployUsdcDejtrsyMainnet.s.sol";
import {ActivateMarketMotions} from "../../ActivateMarketMotions.sol";
import {Motion} from "../../EasyTrackMotions.sol";
import {MarketManagerActionsMotions} from "../../MarketManagerActionsMotions.sol";
import {MotionBase} from "../../MotionBase.s.sol";

/// @notice Activates the mainnet USDC/deJAAA and USDC/deJTRSY markets with the choices of their deploy scripts, and
///         sets the WETH/wstETH market's activation delays to 1 hour minimum and 4 hours maximum, the rest of its
///         collateral activation config unchanged.
contract ActivateUsdcDejaaaDejtrsyMainnet is MotionBase {
    function chainId() public pure override returns (uint256) {
        return 1;
    }

    function _motions() internal override returns (Motion[] memory motions) {
        motions = new Motion[](3);
        motions[0] = ActivateMarketMotions.motion(new DeployUsdcDejaaaMainnet().recordedActivationParams());
        motions[1] = ActivateMarketMotions.motion(new DeployUsdcDejtrsyMainnet().recordedActivationParams());
        motions[2] = MarketManagerActionsMotions.setCollateralActivationConfig(
            0xe4af8961b4e5a779b85d8c461be1007e4b78a7933976e0a5f23121682020de29, // WETH/wstETH
            CollateralActivationConfig({
                minActivationDelay: 1 hours,
                maxActivationDelay: 4 hours,
                maxDelayInflow: 1_000 ether,
                minDepositAmount: 1 ether,
                activatingLockDuration: 0,
                minActivationAmount: 10 ether,
                maxGuardiansQuorumDelay: 48 hours,
                delayPerStrike: 12 hours,
                delayPerSuspect: 12 hours
            })
        );
    }
}
