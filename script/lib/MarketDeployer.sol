// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {IOracle} from "@lido-lend/src/interfaces/IOracle.sol";
import {ILidoLend} from "@lido-lend/src/interfaces/ILidoLend.sol";
import {Id, MarketParams} from "@lido-lend/src/interfaces/IMorpho.sol";
import {IIrmConfigFactory} from "@lido-lend-irm/src/irm-config-factory/interfaces/IIrmConfigFactory.sol";
import {AdaptiveCurveParams} from "@lido-lend-irm/src/adaptive-curve-irm/interfaces/IAdaptiveCurveTypes.sol";
import {GuardianSignals} from "../../src/GuardianSignals.sol";
import {LidoLendMarketFactory} from "../../src/periphery/LidoLendMarketFactory.sol";
import {OssifiableProxy} from "../../src/proxy/OssifiableProxy.sol";
import {ProtocolAddresses} from "./ProtocolDeployer.sol";

/// @dev A market's deploy config.
struct MarketDeployConfig {
    bytes32 guardianGroup;
    LidoLendMarketFactory.MarketSpec market;
    LidoLendMarketFactory.ERC4626WrapperSpec wrapper;
    LidoLendMarketFactory.GuardianSpec committee;
    AdaptiveCurveParams curve;
}

/// @dev A market's contracts and the block of their deployment, zero for a market deployed in this run.
struct MarketDeploymentResult {
    uint256 deployedBlock;
    Id id;
    MarketParams params;
    address controller;
    address vault;
    address guardianSignals;
    address irmConfig;
}

/// @dev The choices of the Easy Track motion that activates the market: the CircuitBreaker pauser committee, the market
///      steward, settlement and the fee.
struct ActivationMotionConfig {
    address pauser;
    address steward;
    bool enableSettlement;
    uint256 fee;
}

/// @dev The calldata of the Easy Track activation motion is `abi.encode` of this struct. `preseedVault` is the market's
///      vault.
struct ActivationParams {
    MarketParams marketParams;
    address irmConfig;
    address controller;
    bool enableSettlement;
    address steward;
    address pauserCommittee;
    address preseedVault;
    uint256 fee;
}

/// @dev A deployed market's addresses and `deployedBlock`, the block of its first deployment transaction, from which
///      the controller's logs are complete; zero until the market is deployed.
struct MarketDeploymentRecord {
    uint256 deployedBlock;
    address oracle;
    address guardianSignals;
    address controller;
    address vault;
    address irmConfig;
}

/// @dev One call of the activation: its target and calldata.
struct ActivationCall {
    address target;
    bytes data;
}

/// @dev The calls of a market's activation motion, each on its own contract: the adaptive curve IRM, the IRM router,
///      the owner facade, the risk-steward dashboard and the CircuitBreaker.
interface IMarketActivation {
    function applyIrmConfig(MarketParams calldata params, address config) external;
    function setMarketIrm(MarketParams calldata params, address irm) external;
    function createMarket(MarketParams calldata params, address controller, bool enableSettlement) external;
    function setFee(MarketParams calldata params, uint256 fee) external;
    function addMarketSteward(Id id, address steward) external;
    function registerPauser(address pausable, address pauser) external;
}

interface IDeploymentManager {
    function manager() external view returns (address);
}

interface IDeploymentCircuitBreaker {
    function ADMIN() external view returns (address);
}

interface IPriceFeedProxyView {
    function proxy__getAdmin() external view returns (address);
    function proxy__getImplementation() external view returns (address);
}

/// @notice Deploys a market over a protocol and builds the calls that activate it.
library MarketDeployer {
    error MissingActivationActor();
    error WrongChain(uint256 expected, uint256 actual);
    error MissingCode(address account);
    error IncompatibleDependency(bytes32 field, address expected, address actual);
    error MissingCommittee();
    error PriceFeedCodeMismatch(address component);

    /// @notice A new market over `p` from `c`, whose `market.oracle` is set. A zero `market.guardianSignals` deploys a
    ///         registry with `guardianGroup` as the salt; an address reuses it after the factory's check.
    function deployMarket(ProtocolAddresses memory p, MarketDeployConfig memory c)
        internal
        returns (MarketDeploymentResult memory d)
    {
        checkProtocol(p);
        checkMarket(c);
        address implementation = IPriceFeedProxyView(c.market.oracle).proxy__getImplementation();
        checkPriceFeedProxy(c.market.oracle, p.agent, implementation.codehash);

        LidoLendMarketFactory f = LidoLendMarketFactory(p.factory);
        if (c.market.guardianSignals == address(0)) {
            c.market.guardianSignals = f.deployGuardianSignals(c.committee, c.guardianGroup);
        } else {
            f.validateGuardianSignals(c.market.guardianSignals, c.committee);
        }

        d.guardianSignals = c.market.guardianSignals;
        d.irmConfig = IIrmConfigFactory(p.irmConfigFactory).getOrDeployAdaptiveCurveConfig(c.curve);
        d.params = MarketParams({
            loanToken: c.market.loanToken,
            collateralToken: c.market.collateralToken,
            oracle: c.market.oracle,
            irm: p.irmRouter,
            lltv: c.market.lltv
        });
        (d.id, d.controller, d.vault) = f.deployMarketComponents(c.market, c.wrapper);
    }

    /// @notice The address at which `f.deployGuardianSignals(committee, group)` called by `caller` creates its
    ///         registry: the factory's `CREATE2` under the caller's salt, over the proxy that `initialize`s the
    ///         registry with the committee's guardians and quorum.
    function guardianSignalsAddress(
        LidoLendMarketFactory f,
        LidoLendMarketFactory.GuardianSpec memory committee,
        bytes32 group,
        address caller
    ) internal view returns (address) {
        bytes memory initData = abi.encodeCall(
            GuardianSignals.initialize, (address(f), committee.guardians, committee.quorum)
        );
        bytes32 initCodeHash = keccak256(
            abi.encodePacked(
                type(OssifiableProxy).creationCode, abi.encode(f.GUARDIAN_SIGNALS_IMPL(), f.ADMIN(), initData)
            )
        );
        bytes32 salt = keccak256(abi.encode(caller, group));
        return address(uint160(uint256(keccak256(abi.encodePacked(bytes1(0xff), address(f), salt, initCodeHash)))));
    }

    /// @notice Reverts unless `p` is a consistent protocol on the chain in use.
    function checkProtocol(ProtocolAddresses memory p) internal view {
        if (block.chainid != p.chainId) revert WrongChain(p.chainId, block.chainid);
        requireCode(p.core);
        requireCode(p.factory);
        requireCode(p.ownerFacade);
        requireCode(p.irmRouter);
        requireCode(p.adaptiveCurveIrm);
        requireCode(p.irmConfigFactory);
        requireCode(p.dashboard);
        requireCode(p.circuitBreaker);
        LidoLendMarketFactory f = LidoLendMarketFactory(p.factory);
        same("core", p.core, f.LIDO_LEND());
        same("facade", p.ownerFacade, address(f.LIDO_LEND_OWNER()));
        same("router", p.irmRouter, address(f.IRM_ROUTER()));
        same("dashboard", p.dashboard, f.RISK_STEWARD_DASHBOARD());
        same("circuitBreaker", p.circuitBreaker, f.CIRCUIT_BREAKER());
        same("resealManager", p.resealManager, f.RESEAL_MANAGER());
        same("agent", p.agent, f.ADMIN());
        same("core.owner", p.ownerFacade, ILidoLend(p.core).owner());
        same("router.manager", p.executor, IDeploymentManager(p.irmRouter).manager());
        same("circuitBreaker.admin", p.executor, IDeploymentCircuitBreaker(p.circuitBreaker).ADMIN());
    }

    /// @notice Reverts unless `c`'s tokens have code and its committee has guardians and a quorum.
    function checkMarket(MarketDeployConfig memory c) internal view {
        requireCode(c.market.loanToken);
        requireCode(c.market.collateralToken);
        if (c.committee.guardians.length == 0 || c.committee.quorum == 0) revert MissingCommittee();
    }

    /// @notice Reverts unless `priceFeed` is an `OssifiableProxy` that `admin` administers, over an implementation
    ///         with `implementationCodeHash`, with a non-zero price.
    function checkPriceFeedProxy(address priceFeed, address admin, bytes32 implementationCodeHash) internal view {
        requireCode(priceFeed);
        IPriceFeedProxyView proxy = IPriceFeedProxyView(priceFeed);
        same("priceFeed.admin", admin, proxy.proxy__getAdmin());
        if (priceFeed.codehash != keccak256(type(OssifiableProxy).runtimeCode)) {
            revert PriceFeedCodeMismatch(priceFeed);
        }
        address implementation = proxy.proxy__getImplementation();
        if (implementation.codehash != implementationCodeHash) revert PriceFeedCodeMismatch(implementation);
        require(IOracle(priceFeed).price() != 0, "Price feed is zero");
    }

    /// @notice The activation motion's calldata for the market `d` with the choices `a`.
    function activationParams(MarketDeploymentResult memory d, ActivationMotionConfig memory a)
        internal
        pure
        returns (ActivationParams memory)
    {
        if (a.pauser == address(0) || a.steward == address(0)) revert MissingActivationActor();
        return ActivationParams({
            marketParams: d.params,
            irmConfig: d.irmConfig,
            controller: d.controller,
            enableSettlement: a.enableSettlement,
            steward: a.steward,
            pauserCommittee: a.pauser,
            preseedVault: d.vault,
            fee: a.fee
        });
    }

    /// @notice The activation's calls for the market `d` over `p`, without the preseed, in order: the IRM config and
    ///         route, the creation, a non-zero fee, the steward and the pauser. The executor sends them.
    function activationCalls(
        ProtocolAddresses memory p,
        MarketDeploymentResult memory d,
        ActivationMotionConfig memory a
    ) internal pure returns (ActivationCall[] memory calls) {
        ActivationParams memory params = activationParams(d, a);
        calls = new ActivationCall[](params.fee == 0 ? 5 : 6);
        uint256 i;
        calls[i++] = ActivationCall(
            p.adaptiveCurveIrm, abi.encodeCall(IMarketActivation.applyIrmConfig, (d.params, d.irmConfig))
        );
        calls[i++] =
            ActivationCall(p.irmRouter, abi.encodeCall(IMarketActivation.setMarketIrm, (d.params, p.adaptiveCurveIrm)));
        calls[i++] = ActivationCall(
            p.ownerFacade,
            abi.encodeCall(IMarketActivation.createMarket, (d.params, d.controller, params.enableSettlement))
        );
        if (params.fee != 0) {
            calls[i++] = ActivationCall(p.ownerFacade, abi.encodeCall(IMarketActivation.setFee, (d.params, params.fee)));
        }
        calls[i++] =
            ActivationCall(p.dashboard, abi.encodeCall(IMarketActivation.addMarketSteward, (d.id, params.steward)));
        calls[i++] = ActivationCall(
            p.circuitBreaker, abi.encodeCall(IMarketActivation.registerPauser, (d.controller, params.pauserCommittee))
        );
    }

    /// @notice `calls` as an EVMScript: its spec id, then each call as its target, its calldata length and its
    ///         calldata.
    function evmScript(ActivationCall[] memory calls) internal pure returns (bytes memory script) {
        script = abi.encodePacked(bytes4(0x00000001));
        for (uint256 i; i < calls.length; ++i) {
            script =
                bytes.concat(script, abi.encodePacked(calls[i].target, uint32(calls[i].data.length), calls[i].data));
        }
    }

    function requireCode(address account) internal view {
        if (account.code.length == 0) revert MissingCode(account);
    }

    function same(bytes32 field, address expected, address actual) internal pure {
        if (expected != actual) revert IncompatibleDependency(field, expected, actual);
    }
}
