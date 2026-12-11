// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {AdaptiveCurveParams} from "@lido-lend-irm/src/adaptive-curve-irm/interfaces/IAdaptiveCurveTypes.sol";
import {CollateralActivationConfig} from "../../../../src/types/CollateralActivationTypes.sol";
import {SettlementConfig} from "../../../../src/types/SettlementTypes.sol";
import {CentrifugeNavOracle} from "../../../../src/oracle/CentrifugeNavOracle.sol";
import {TrailingAnchorOracleBase} from "../../../../src/oracle/TrailingAnchorOracleBase.sol";
import {ActivationMotionConfig, MarketDeployConfig, MarketDeploymentRecord} from "../../DeployMarketBase.s.sol";
import {DeployTrailingAnchorMarketBase} from "../../DeployTrailingAnchorMarketBase.s.sol";
import {CentrifugeMocks} from "../CentrifugeMocks.sol";

/// @notice USDC/deJAAA on Hoodi over the Hoodi mock of deJAAA: the JAAA pair's mainnet launch parameters with the Hoodi
///         WETH/wstETH market's activation timing and roles.
contract DeployUsdcDejaaaHoodi is DeployTrailingAnchorMarketBase {
    /// @dev hUSDC, the mock vault's asset.
    address internal constant USDC = CentrifugeMocks.HUSDC;

    function getDeployConfig() public pure override returns (MarketDeployConfig memory c) {
        c.guardianGroup = keccak256("shared");

        c.market.loanToken = USDC;
        c.market.collateralToken = CentrifugeMocks.dejaaa();
        c.market.guardianSignals = 0x576d79cCBe808Ff0d3DA94D1dCb6bf7b24b7B97f; // shared by USDC/deJAAA and USDC/deJTRSY
        c.market.lltv = 0.94e18;
        c.market.supplyCap = 5_000_000e6;
        c.market.activationConfig = CollateralActivationConfig({
            minActivationDelay: 10 minutes,
            maxActivationDelay: 2 hours,
            maxDelayInflow: 1_000_000 ether,
            minDepositAmount: 2_500 ether,
            activatingLockDuration: 0,
            minActivationAmount: 25_000 ether,
            maxGuardiansQuorumDelay: 36 hours,
            delayPerStrike: 2 hours,
            delayPerSuspect: 2 hours
        });
        c.market.settlementConfig = SettlementConfig({
            sliceFloorBps: 100, sliceFloorAssets: 20_000e6, fullCutBelowCollateral: 25_000 ether, ltvStepBps: 100
        });

        c.wrapper.name = "Lido Lend USDC (deJAAA)";
        c.wrapper.symbol = "lendUSDCdeJAAA";

        c.committee.guardians = new address[](2);
        c.committee.guardians[0] = 0xe9bFDBB915b734D10aA53B3838371F67a7704102; // Hoodi guardian EOA
        c.committee.guardians[1] = 0xA6b2dbCCE7895347A62b4409d29bA7ce29A74655; // Hoodi multisig, the backup
        c.committee.quorum = 1;
        c.committee.suspectWindow = 1 days;

        // 0.9 and 2 times JAAA's APR, 4.34%.
        c.curve = AdaptiveCurveParams({
            curveSteepness: 4e18,
            adjustmentSpeed: 50 ether / int256(365 days),
            targetUtilization: 0.95e18,
            initialRateAtTarget: 0.03906 ether / int256(365 days),
            minRateAtTarget: 0.001 ether / int256(365 days),
            maxRateAtTarget: 0.0868 ether / int256(365 days),
            maxBorrowRate: uint256(0.0868 ether) / 365 days
        });
    }

    function getActivationMotionConfig() public pure override returns (ActivationMotionConfig memory a) {
        a.pauser = 0x8223d372898CA8f185F24b5EDA373FDaea16B1c6; // pauser committee
        a.steward = 0xe65b86bB03Bd1B11BF39C6d87060c7A52236988D; // Risk Steward Committee Safe
        a.enableSettlement = true;
        a.fee = 0.01e18;
    }

    function getOrDeployPriceOracle() internal override returns (address oracle) {
        CentrifugeNavOracle implementation = new CentrifugeNavOracle({
            vault: CentrifugeMocks.dejaaaVault(),
            maxPriceAge: 7 days,
            loanToken: USDC,
            collateralToken: CentrifugeMocks.dejaaa()
        });
        // The mock vault's price grows from its start, so the seed range is 1% on either side of its price at the run.
        uint256 price = implementation.VAULT().convertToAssets(1e36 / implementation.PRICE_SCALE());
        oracle = _deployTrailingAnchorOracle({
            implementation: address(implementation),
            parameters: TrailingAnchorOracleBase.Parameters({
                maxPriceAboveAnchor: 0.0015e18,
                maxPriceBelowAnchor: 0.0025e18,
                maxAnchorContinuousRiseRate: 0.07e18,
                maxAnchorContinuousFallRate: 0.01e18,
                maxAnchorBelowBase: 0.0335e18,
                maxAnchorAboveBase: 0.006e18,
                reanchorDelay: 12 hours,
                reanchorWindow: 1 days
            }),
            seedMinPrice: price * 99 / 100,
            seedMaxPrice: price * 101 / 100
        });
    }

    function getDeployment() internal pure override returns (MarketDeploymentRecord memory d) {
        d.deployedBlock = 4168623;
        d.oracle = 0xc6F2a2b48187167058D85cF8782Db8449c603eEe;
        d.guardianSignals = 0x576d79cCBe808Ff0d3DA94D1dCb6bf7b24b7B97f;
        d.controller = 0x4FcA79FA545bFE66f84957675E3D26a42a4C0Bcc;
        d.vault = 0x939AD2d08985E4Ba3D089897d0694740973Fb0A9;
        d.irmConfig = 0x60871ADFD0C5D364ecb7a6375EaAbf0C9c1FCe55;
    }
}
