// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {Script} from "forge-std/Script.sol";
import {MarketParams} from "@lido-lend/src/interfaces/IMorpho.sol";
import {MarketParamsLib} from "@lido-lend/src/libraries/MarketParamsLib.sol";
import {LidoLendMarketFactory} from "../../src/periphery/LidoLendMarketFactory.sol";
import {OssifiableProxy} from "../../src/proxy/OssifiableProxy.sol";
import {ProtocolAddresses} from "../lib/ProtocolDeployer.sol";
import {RecordedProtocol} from "../lib/RecordedProtocol.sol";
import {
    ActivationMotionConfig,
    ActivationParams,
    IPriceFeedProxyView,
    MarketDeployConfig,
    MarketDeployer,
    MarketDeploymentRecord,
    MarketDeploymentResult
} from "../lib/MarketDeployer.sol";

/// @notice Deploys one market. A market script gives `getDeployConfig()`, `getActivationMotionConfig()`, its price
///         oracle and, once the market is deployed, `getDeployment()` with its addresses; this contract does the
///         rest. `run()` deploys inside a broadcast; `getOrDeploy` is the market, and `deploy` deploys one for other
///         parameters without a broadcast. `activationParams` and `activationScript` are the calldata and the calls
///         of the motion that creates it.
abstract contract DeployMarketBase is Script {
    using MarketParamsLib for MarketParams;

    /// @notice `getDeployment()` gives a deployed market.
    error AlreadyDeployed();

    /// @notice The market has no deployment to activate.
    error NothingToActivate();

    /// @notice The protocol that the market is deployed to, for the hooks.
    ProtocolAddresses internal protocol;
    /// @notice The account that sends the calls, which an oracle may take as its first admin.
    address internal deployer;

    /// @notice Whether `getDeployment()` records the market.
    function isRecorded() external pure returns (bool) {
        return getDeployment().deployedBlock != 0;
    }

    /// @notice The market's deploy config. A zero `market.guardianSignals` takes the registry that this deployer's
    ///         earlier market of the same `guardianGroup` and committee created, else deploys one with `guardianGroup`
    ///         as the salt, and a zero `market.oracle` takes the oracle from `getOrDeployPriceOracle`; an address
    ///         reuses that contract after its checks.
    function getDeployConfig() public pure virtual returns (MarketDeployConfig memory);

    /// @notice The choices of the Easy Track motion that activates the market.
    function getActivationMotionConfig() public pure virtual returns (ActivationMotionConfig memory);

    /// @notice The market's price oracle: an existing one, or a new one from `_deployProxy`.
    function getOrDeployPriceOracle() internal virtual returns (address);

    /// @notice The deployed market, written by hand; empty until it is deployed.
    function getDeployment() internal pure virtual returns (MarketDeploymentRecord memory) {}

    function run() external returns (MarketDeploymentResult memory deployed) {
        if (getDeployment().deployedBlock != 0) revert AlreadyDeployed();
        ProtocolAddresses memory p = RecordedProtocol.current();
        MarketDeployConfig memory parameters = getDeployConfig();
        if (parameters.market.oracle != address(0)) _checkReusedOracle(p, parameters);
        vm.startBroadcast();
        deployed = _deploy(p, parameters, msg.sender);
        vm.stopBroadcast();
    }

    /// @notice The market over `p`: the one that `getDeployment()` gives, whose vault must have code, with its params
    ///         from the deploy config, else a new one from the deploy config as `run()` deploys it, without the
    ///         broadcast.
    function getOrDeploy(ProtocolAddresses memory p) external returns (MarketDeploymentResult memory d) {
        if (getDeployment().deployedBlock == 0) return _deploy(p, getDeployConfig(), address(this));
        d = _recorded(p);
        if (d.vault.code.length == 0) revert MarketDeployer.MissingCode(d.vault);
    }

    /// @dev The market that `getDeployment()` records over `p`, with its params from the deploy config.
    function _recorded(ProtocolAddresses memory p) private pure returns (MarketDeploymentResult memory d) {
        MarketDeploymentRecord memory r = getDeployment();
        MarketDeployConfig memory parameters = getDeployConfig();
        d.deployedBlock = r.deployedBlock;
        d.params = MarketParams({
            loanToken: parameters.market.loanToken,
            collateralToken: parameters.market.collateralToken,
            oracle: r.oracle,
            irm: p.irmRouter,
            lltv: parameters.market.lltv
        });
        d.id = d.params.id();
        d.controller = r.controller;
        d.vault = r.vault;
        d.guardianSignals = r.guardianSignals;
        d.irmConfig = r.irmConfig;
    }

    /// @notice `run()` without the broadcast, for `parameters` derived from the config. A reused oracle is checked
    ///         first against a new build from `getOrDeployPriceOracle`, and the tokens against the config's.
    function deploy(ProtocolAddresses memory p, MarketDeployConfig memory parameters)
        external
        returns (MarketDeploymentResult memory)
    {
        if (parameters.market.oracle != address(0)) _checkReusedOracle(p, parameters);
        return _deploy(p, parameters, address(this));
    }

    /// @dev Checks the reused `parameters.market.oracle` against a new build from `getOrDeployPriceOracle`, made by
    ///      this contract outside any broadcast, and the tokens of `parameters` against the config's.
    function _checkReusedOracle(ProtocolAddresses memory p, MarketDeployConfig memory parameters) private {
        _checkTokens(parameters);
        protocol = p;
        deployer = address(this);
        address built = getOrDeployPriceOracle();
        bytes32 codehash = IPriceFeedProxyView(built).proxy__getImplementation().codehash;
        MarketDeployer.checkPriceFeedProxy(parameters.market.oracle, p.agent, codehash);
    }

    /// @notice The activation motion's calldata for the market `d`, with the config's activation choices.
    function activationParams(MarketDeploymentResult memory d) external pure returns (ActivationParams memory) {
        return _activationParams(d);
    }

    /// @notice The EVMScript of the activation motion's calls for the market `d` over `p`, without the preseed: the IRM
    ///         config and route, the creation, a non-zero fee, the steward and the pauser. An EVMScript is its spec id,
    ///         then each call as its target, its calldata length and its calldata.
    function activationScript(ProtocolAddresses memory p, MarketDeploymentResult memory d)
        external
        pure
        returns (bytes memory)
    {
        return MarketDeployer.evmScript(MarketDeployer.activationCalls(p, d, getActivationMotionConfig()));
    }

    /// @notice The activation motion's calldata params over the recorded market, as the motion scripts build its
    /// motion.
    function recordedActivationParams() external returns (ActivationParams memory) {
        if (getDeployment().deployedBlock == 0) revert NothingToActivate();
        return _activationParams(_recorded(RecordedProtocol.current()));
    }

    /// @notice A new proxy over `implementation` that the Agent administers, initialized in its constructor.
    function _deployProxy(address implementation, bytes memory initialize) internal returns (address) {
        return address(new OssifiableProxy(implementation, protocol.agent, initialize));
    }

    function _deploy(ProtocolAddresses memory p, MarketDeployConfig memory parameters, address sender)
        private
        returns (MarketDeploymentResult memory)
    {
        MarketDeployer.checkProtocol(p);
        _checkTokens(parameters);
        protocol = p;
        deployer = sender;
        MarketDeployer.checkMarket(parameters);
        if (parameters.market.oracle == address(0)) parameters.market.oracle = getOrDeployPriceOracle();
        if (parameters.market.guardianSignals == address(0)) {
            // The factory deploys a registry under its caller's salt, so a second market of the group from the same
            // sender would collide with the first's registry: reuse it.
            address created = MarketDeployer.guardianSignalsAddress(
                LidoLendMarketFactory(p.factory), parameters.committee, parameters.guardianGroup, sender
            );
            if (created.code.length != 0) parameters.market.guardianSignals = created;
        }
        return MarketDeployer.deployMarket(p, parameters);
    }

    function _activationParams(MarketDeploymentResult memory d) private pure returns (ActivationParams memory) {
        return MarketDeployer.activationParams(d, getActivationMotionConfig());
    }

    /// @dev The oracle prices the config's tokens, so the market must have them.
    function _checkTokens(MarketDeployConfig memory parameters) private pure {
        MarketDeployConfig memory expected = getDeployConfig();
        MarketDeployer.same("loanToken", expected.market.loanToken, parameters.market.loanToken);
        MarketDeployer.same("collateralToken", expected.market.collateralToken, parameters.market.collateralToken);
    }
}
