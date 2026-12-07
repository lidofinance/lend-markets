// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

/// @notice Easy Track's factories over the Mainnet protocol, written by hand: the easy-track repository deploys them
///         after the core, and a vote registers them.
library EasyTrackMainnet {
    /// @notice `LidoLendActivateMarket`, whose motions activate markets; zero until it is deployed.
    address internal constant ACTIVATE_MARKET_FACTORY = 0x17bb2A2B5983D29392A5d31D627D4C8B13383fe6;
    /// @notice `LidoLendCircuitBreakerActions`, whose motions register a market's pauser and set the CircuitBreaker's
    /// durations.
    address internal constant CIRCUIT_BREAKER_ACTIONS_FACTORY = 0x4e89cc970F0DBAE2f8C38C083D5D345B4F9e76b8;
    /// @notice `LidoLendGuardianActions`, whose motions change a market's guardians, quorum and suspect window, and
    /// unban accounts.
    address internal constant GUARDIAN_ACTIONS_FACTORY = 0x9fE41afb2114bF9430D7f9B1Fb65f0a4B9DeF779;
    /// @notice `LidoLendMarketManagerActions`, whose motions change a market's configs, supply cap and fee, and
    /// unfreeze markets.
    address internal constant MARKET_MANAGER_ACTIONS_FACTORY = 0x9D75EaE321976e85e472847AFD21246F1f87dC43;
    /// @notice `LidoLendRiskStewardActions`, whose motions add and remove a market's risk stewards.
    address internal constant RISK_STEWARD_ACTIONS_FACTORY = 0x7276CE5f92911216d41C7b0A9C3575DE873763E9;
    /// @notice `LidoLendApplyIrmConfig`, whose motions apply a curve config to a market's adaptive curve IRM.
    address internal constant APPLY_IRM_CONFIG_FACTORY = 0x5795E73C0c2007ceD7D65cE4FC21c0C09F14C668;
    /// @notice `LidoLendExitBookActions`, whose motions allow markets and vaults on the exit books.
    address internal constant EXIT_BOOK_ACTIONS_FACTORY = 0xA30b212c3657fa745feaE4b48B7Eb0A8F429C604;
}
