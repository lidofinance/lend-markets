// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

/// @notice Easy Track's factories over the Hoodi protocol, written by hand: the easy-track repository deploys them
///         after the core, and a vote registers them.
library EasyTrackHoodi {
    /// @notice `LidoLendActivateMarket`, whose motions activate markets; zero until it is deployed.
    address internal constant ACTIVATE_MARKET_FACTORY = 0xC4F75E3Da78230Ff9235A2E5Cf6F1962C56A4C69;
    /// @notice `LidoLendCircuitBreakerActions`, whose motions register a market's pauser and set the CircuitBreaker's
    /// durations.
    address internal constant CIRCUIT_BREAKER_ACTIONS_FACTORY = 0x812Ea1494d53d8D1ba479c4c1D88c9d680ea88C5;
    /// @notice `LidoLendGuardianActions`, whose motions change a market's guardians, quorum and suspect window, and
    /// unban accounts.
    address internal constant GUARDIAN_ACTIONS_FACTORY = 0x8df659bC546c1FED3eB761b14922098c0AD3Ad5B;
    /// @notice `LidoLendMarketManagerActions`, whose motions change a market's configs, supply cap and fee, and
    /// unfreeze markets.
    address internal constant MARKET_MANAGER_ACTIONS_FACTORY = 0x915570870A6e9D141BF25ab155684e7fa2843356;
    /// @notice `LidoLendRiskStewardActions`, whose motions add and remove a market's risk stewards.
    address internal constant RISK_STEWARD_ACTIONS_FACTORY = 0xeF584E7fBbE0fCe7463dC00c063462973e5cbDa4;
    /// @notice `LidoLendApplyIrmConfig`, whose motions apply a curve config to a market's adaptive curve IRM.
    address internal constant APPLY_IRM_CONFIG_FACTORY = 0xca22a45A392d201EaaE540Fb12cA360Db9d847B2;
    /// @notice `LidoLendExitBookActions`, whose motions allow markets and vaults on the exit books.
    address internal constant EXIT_BOOK_ACTIONS_FACTORY = 0xC520f27acEF637B4F07Cce4a2B18c643F27f4D14;
}
