// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {ProtocolAddresses} from "./ProtocolDeployer.sol";
import {DeployCoreMainnet} from "../deploy/mainnet/DeployCoreMainnet.s.sol";
import {EasyTrackMainnet} from "../deploy/mainnet/EasyTrackMainnet.sol";
import {DeployCoreHoodi} from "../deploy/hoodi/DeployCoreHoodi.s.sol";
import {EasyTrackHoodi} from "../deploy/hoodi/EasyTrackHoodi.sol";

/// @notice Easy Track's Lido Lend factories on one network.
struct EasyTrackFactories {
    address activateMarket;
    address circuitBreakerActions;
    address guardianActions;
    address marketManagerActions;
    address riskStewardActions;
    address applyIrmConfig;
    address exitBookActions;
}

/// @notice The records of the network in use: its protocol, as its core script gives it, and Easy Track's factories
///         over it.
library RecordedProtocol {
    error UnsupportedChain(uint256 chainId);

    /// @notice The protocol of the chain in use; a script outside a test refuses a chain without one.
    function current() internal returns (ProtocolAddresses memory) {
        if (block.chainid == 1) return new DeployCoreMainnet().getOrDeploy();
        if (block.chainid == 560048) return new DeployCoreHoodi().getOrDeploy();
        revert UnsupportedChain(block.chainid);
    }

    /// @notice Easy Track's `LidoLendActivateMarket` on the chain in use; zero until it is deployed. Easy Track runs
    ///         its motions only once a vote registers it.
    function activateMarketFactory() internal view returns (address) {
        return easyTrackFactories().activateMarket;
    }

    /// @notice Easy Track's Lido Lend factories on the chain in use. Easy Track runs a factory's motions only once
    ///         a vote registers it.
    function easyTrackFactories() internal view returns (EasyTrackFactories memory) {
        if (block.chainid == 1) {
            return EasyTrackFactories({
                activateMarket: EasyTrackMainnet.ACTIVATE_MARKET_FACTORY,
                circuitBreakerActions: EasyTrackMainnet.CIRCUIT_BREAKER_ACTIONS_FACTORY,
                guardianActions: EasyTrackMainnet.GUARDIAN_ACTIONS_FACTORY,
                marketManagerActions: EasyTrackMainnet.MARKET_MANAGER_ACTIONS_FACTORY,
                riskStewardActions: EasyTrackMainnet.RISK_STEWARD_ACTIONS_FACTORY,
                applyIrmConfig: EasyTrackMainnet.APPLY_IRM_CONFIG_FACTORY,
                exitBookActions: EasyTrackMainnet.EXIT_BOOK_ACTIONS_FACTORY
            });
        }
        if (block.chainid == 560048) {
            return EasyTrackFactories({
                activateMarket: EasyTrackHoodi.ACTIVATE_MARKET_FACTORY,
                circuitBreakerActions: EasyTrackHoodi.CIRCUIT_BREAKER_ACTIONS_FACTORY,
                guardianActions: EasyTrackHoodi.GUARDIAN_ACTIONS_FACTORY,
                marketManagerActions: EasyTrackHoodi.MARKET_MANAGER_ACTIONS_FACTORY,
                riskStewardActions: EasyTrackHoodi.RISK_STEWARD_ACTIONS_FACTORY,
                applyIrmConfig: EasyTrackHoodi.APPLY_IRM_CONFIG_FACTORY,
                exitBookActions: EasyTrackHoodi.EXIT_BOOK_ACTIONS_FACTORY
            });
        }
        revert UnsupportedChain(block.chainid);
    }
}
