// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {AdaptiveCurveParams} from "@lido-lend-irm/src/adaptive-curve-irm/interfaces/IAdaptiveCurveTypes.sol";
import {CollateralActivationConfig} from "../../../../src/types/CollateralActivationTypes.sol";
import {SettlementConfig} from "../../../../src/types/SettlementTypes.sol";
import {CentrifugeNavOracle} from "../../../../src/oracle/CentrifugeNavOracle.sol";
import {TrailingAnchorOracleBase} from "../../../../src/oracle/TrailingAnchorOracleBase.sol";
import {ActivationMotionConfig, MarketDeployConfig} from "../../DeployMarketBase.s.sol";
import {DeployTrailingAnchorMarketBase} from "../../DeployTrailingAnchorMarketBase.s.sol";

/// @notice USDC/deJTRSY with the JTRSY pair's launch parameters.
contract DeployUsdcDejtrsyMainnet is DeployTrailingAnchorMarketBase {
    address internal constant USDC = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48;
    address internal constant DEJTRSY = 0xA6233014B9b7aaa74f38fa1977ffC7A89642dC72;
    /// @dev deJTRSY's Centrifuge vault, whose asset is USDC.
    address internal constant VAULT = 0x18Ab9fC0B2e4Fef9e0e03c8EC63BA287a3238257;

    function getDeployConfig() public pure override returns (MarketDeployConfig memory c) {
        c.guardianGroup = keccak256("centrifuge"); // one guardian registry for the markets on Centrifuge tokens

        c.market.loanToken = USDC;
        c.market.collateralToken = DEJTRSY;
        c.market.lltv = 0.965e18;
        c.market.supplyCap = 5_000_000e6;
        c.market.activationConfig = CollateralActivationConfig({
            minActivationDelay: 2 hours,
            maxActivationDelay: 8 hours,
            maxDelayInflow: 1_000_000 ether,
            minDepositAmount: 2_500 ether,
            activatingLockDuration: 0,
            minActivationAmount: 25_000 ether,
            maxGuardiansQuorumDelay: 48 hours,
            delayPerStrike: 12 hours,
            delayPerSuspect: 12 hours
        });
        c.market.settlementConfig = SettlementConfig({
            sliceFloorBps: 100, sliceFloorAssets: 20_000e6, fullCutBelowCollateral: 25_000 ether, ltvStepBps: 100
        });

        c.wrapper.name = "Lido Lend USDC (deJTRSY)";
        c.wrapper.symbol = "lendUSDCdeJTRSY";

        c.committee.guardians = new address[](1);
        c.committee.guardians[0] = 0x1011E8a0668da8bbED925cB5A6DA5aa128C2BB5E; // Risk Steward
        c.committee.quorum = 1;
        c.committee.suspectWindow = 1 days;

        // 0.9 and 2 times JTRSY's APR, 3.32%.
        c.curve = AdaptiveCurveParams({
            curveSteepness: 4e18,
            adjustmentSpeed: 50 ether / int256(365 days),
            targetUtilization: 0.95e18,
            initialRateAtTarget: 0.02988 ether / int256(365 days),
            minRateAtTarget: 0.001 ether / int256(365 days),
            maxRateAtTarget: 0.0664 ether / int256(365 days),
            maxBorrowRate: uint256(0.0664 ether) / 365 days
        });
    }

    function getActivationMotionConfig() public pure override returns (ActivationMotionConfig memory a) {
        a.pauser = 0x604B13eD638663AA0C1eEF0c3482e51f228BA2E1;
        a.steward = 0x1011E8a0668da8bbED925cB5A6DA5aa128C2BB5E; // Risk Steward
        a.enableSettlement = true;
        a.fee = 0.01e18;
    }

    function getOrDeployPriceOracle() internal override returns (address oracle) {
        // Draft: the seed range is about 1% around 1.0432 at block 26466654 (2026-11-22). Set it from the source on
        // the deploy day.
        oracle = _deployTrailingAnchorOracle({
            implementation: address(
                new CentrifugeNavOracle({vault: VAULT, maxPriceAge: 7 days, loanToken: USDC, collateralToken: DEJTRSY})
            ),
            parameters: TrailingAnchorOracleBase.Parameters({
                maxPriceAboveAnchor: 0.0005e18,
                maxPriceBelowAnchor: 0.001e18,
                maxAnchorContinuousRiseRate: 0.055e18,
                maxAnchorContinuousFallRate: 0.005e18,
                maxAnchorBelowBase: 0.019e18,
                maxAnchorAboveBase: 0.0005e18,
                reanchorDelay: 12 hours,
                reanchorWindow: 1 days
            }),
            seedMinPrice: 1.032e18,
            seedMaxPrice: 1.054e18
        });
    }
}
