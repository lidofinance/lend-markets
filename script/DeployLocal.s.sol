// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {Script, console2} from "forge-std/Script.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {Id, IMorpho} from "@lido-lend/src/interfaces/IMorpho.sol";

import {LidoLendMarketFactory} from "../src/periphery/LidoLendMarketFactory.sol";
import {OssifiableProxy} from "../src/proxy/OssifiableProxy.sol";
import {CollateralActivationConfig} from "../src/types/CollateralActivationTypes.sol";
import {SettlementConfig} from "../src/types/SettlementTypes.sol";
import {BundlerAddresses, BundlerDeployer, BundlerParameters} from "./lib/BundlerDeployer.sol";
import {
    ActivationCall,
    ActivationMotionConfig,
    IDeploymentManager,
    MarketDeployConfig,
    MarketDeployer,
    MarketDeploymentResult
} from "./lib/MarketDeployer.sol";
import {
    CoreConfig,
    ExitBookAddresses,
    ExitBooksConfig,
    ProtocolAddresses,
    ProtocolDeployer
} from "./lib/ProtocolDeployer.sol";
import {DeployCoreMainnet} from "./deploy/mainnet/DeployCoreMainnet.s.sol";
import {DeployExitBooksMainnet} from "./deploy/mainnet/DeployExitBooksMainnet.s.sol";
import {DeployWethWstethMainnet} from "./deploy/mainnet/markets/DeployWethWstethMainnet.s.sol";
import {PreseedLib} from "../test/setup/PreseedLib.sol";
import {MockERC20, MockPriceOracle, MockStETH, MockWETH, MockWstETH} from "../test/setup/Mocks.sol";

/// @notice A local stack on anvil through the production deploy code, with mainnet's parameters: the protocol and a
///         CircuitBreaker, the exit books, mock WETH, stETH and wstETH, the bundler, and an activated and preseeded
///         WETH/wstETH market over a mock oracle. Each role is its own account of anvil's default mnemonic; the
///         executor sends the activation calls in place of Easy Track. Log labels are parsed by tools.
contract DeployLocal is Script, ProtocolDeployer {
    struct Accounts {
        uint256 deployerKey;
        uint256 executorKey;
        address deployer;
        address agent;
        address executor;
        address resealManager;
        address riskSteward;
        address pauser;
    }

    struct LocalDeployment {
        ProtocolAddresses protocol;
        ExitBookAddresses exitBooks;
        address weth;
        address stEth;
        address wstEth;
        BundlerAddresses bundler;
        MarketDeploymentResult market;
    }

    uint256 internal constant CHAIN_ID = 31337;
    string internal constant MNEMONIC = "test test test test test test test test test test test junk";

    /// @notice The whole local stack.
    function run() external returns (LocalDeployment memory d) {
        _requireChainId(CHAIN_ID);
        Accounts memory a = accounts();
        CoreConfig memory core = new DeployCoreMainnet().getConfig();
        core.chainId = CHAIN_ID;
        core.admin = a.agent;
        core.manager = a.executor;
        core.resealManager = a.resealManager;
        ExitBooksConfig memory books = new DeployExitBooksMainnet().getConfig();
        books.pauser = a.riskSteward;
        DeployWethWstethMainnet market = new DeployWethWstethMainnet();
        MarketDeployConfig memory c = market.getDeployConfig();
        ActivationMotionConfig memory activation = market.getActivationMotionConfig();

        vm.startBroadcast(a.deployerKey);
        d.protocol = _deployProtocol(core, address(0), a.deployer);
        d.exitBooks = _deployExitBooks(d.protocol, books, a.deployer);
        d.weth = address(new MockWETH());
        MockStETH stEth = new MockStETH();
        d.stEth = address(stEth);
        MockWstETH wstEth = new MockWstETH(stEth);
        d.wstEth = address(wstEth);
        d.bundler = BundlerDeployer.deployBundler(d.protocol, BundlerParameters({weth: d.weth, wstEth: d.wstEth}));
        vm.stopBroadcast();

        c.market.loanToken = d.weth;
        c.market.collateralToken = d.wstEth;
        c.committee.guardians = new address[](1);
        c.committee.guardians[0] = a.riskSteward;
        activation.pauser = a.pauser;
        activation.steward = a.riskSteward;
        c.market.oracle = _deployOracle(a, d.protocol, wstEth.stEthPerToken() * 1e18);
        d.market = _deployMarket(a, d.protocol, c, activation);

        _logAccounts(a);
        _logProtocol(d);
        _logMarket(d.market);
    }

    /// @notice A new market over the local protocol of `factory`, on mainnet WETH/wstETH's parameters but for the
    ///         given tokens, price, lltv and supply cap, with its own mock oracle and guardian registry. The config's
    ///         token amounts keep their number of tokens in each token's decimals.
    function createMarket(
        address factory,
        address adaptiveCurveIrm,
        address irmConfigFactory,
        address loan,
        address collateral,
        uint256 oraclePrice,
        uint256 lltv,
        uint256 supplyCap
    ) external returns (MarketDeploymentResult memory d) {
        _requireChainId(CHAIN_ID);
        Accounts memory a = accounts();
        ProtocolAddresses memory p = _protocolOf(factory, adaptiveCurveIrm, irmConfigFactory);
        DeployWethWstethMainnet market = new DeployWethWstethMainnet();
        MarketDeployConfig memory c = market.getDeployConfig();
        ActivationMotionConfig memory activation = market.getActivationMotionConfig();

        string memory loanSymbol = IERC20Metadata(loan).symbol();
        string memory collateralSymbol = IERC20Metadata(collateral).symbol();
        c.market.loanToken = loan;
        c.market.collateralToken = collateral;
        c.market.lltv = lltv;
        c.market.supplyCap = supplyCap;
        _keepTokenCounts(c, loan, collateral);
        c.wrapper.name = string.concat("Lido Lend ", loanSymbol, " (", collateralSymbol, ")");
        c.wrapper.symbol = string.concat("lend", loanSymbol, collateralSymbol);
        c.committee.guardians = new address[](1);
        c.committee.guardians[0] = a.riskSteward;
        activation.pauser = a.pauser;
        activation.steward = a.riskSteward;
        c.market.oracle = _deployOracle(a, p, oraclePrice);
        c.guardianGroup = keccak256(abi.encode(loan, collateral, lltv, c.market.oracle));
        d = _deployMarket(a, p, c, activation);
        _logMarket(d);
    }

    /// @notice A new mock token that anyone can mint.
    function deployToken(string calldata symbol, uint8 decimals) external returns (address token) {
        _requireChainId(CHAIN_ID);
        vm.startBroadcast(accounts().deployerKey);
        token = address(new MockERC20(symbol, symbol, decimals));
        vm.stopBroadcast();
        console2.log("token              :", token);
    }

    /// @notice The local roles: anvil's default-mnemonic accounts 0 to 5.
    function accounts() public pure returns (Accounts memory a) {
        a.deployerKey = vm.deriveKey(MNEMONIC, 0);
        a.executorKey = vm.deriveKey(MNEMONIC, 2);
        a.deployer = vm.addr(a.deployerKey);
        a.agent = vm.addr(vm.deriveKey(MNEMONIC, 1));
        a.executor = vm.addr(a.executorKey);
        a.resealManager = vm.addr(vm.deriveKey(MNEMONIC, 3));
        a.riskSteward = vm.addr(vm.deriveKey(MNEMONIC, 4));
        a.pauser = vm.addr(vm.deriveKey(MNEMONIC, 5));
    }

    /// @dev `c`'s token amounts, set for 18-decimal tokens, as the same numbers of `loan` and `collateral` tokens.
    function _keepTokenCounts(MarketDeployConfig memory c, address loan, address collateral) private view {
        CollateralActivationConfig memory activationConfig = c.market.activationConfig;
        activationConfig.maxDelayInflow = SafeCast.toUint128(_inDecimalsOf(activationConfig.maxDelayInflow, collateral));
        activationConfig.minDepositAmount =
            SafeCast.toUint128(_inDecimalsOf(activationConfig.minDepositAmount, collateral));
        activationConfig.minActivationAmount =
            SafeCast.toUint128(_inDecimalsOf(activationConfig.minActivationAmount, collateral));
        SettlementConfig memory settlement = c.market.settlementConfig;
        settlement.sliceFloorAssets = SafeCast.toUint96(_inDecimalsOf(settlement.sliceFloorAssets, loan));
        settlement.fullCutBelowCollateral =
            SafeCast.toUint96(_inDecimalsOf(settlement.fullCutBelowCollateral, collateral));
    }

    /// @dev `amount` of an 18-decimal token as the same number of tokens of `token`.
    function _inDecimalsOf(uint256 amount, address token) private view returns (uint256) {
        return amount * 10 ** IERC20Metadata(token).decimals() / 1e18;
    }

    /// @dev A mock oracle at `price` behind a proxy that the Agent administers, as the deployer.
    function _deployOracle(Accounts memory a, ProtocolAddresses memory p, uint256 price)
        private
        returns (address oracle)
    {
        vm.startBroadcast(a.deployerKey);
        oracle = address(
            new OssifiableProxy(
                address(new MockPriceOracle()), p.agent, abi.encodeCall(MockPriceOracle.initialize, (price))
            )
        );
        vm.stopBroadcast();
    }

    /// @dev Deploys the market as the deployer, activates it as the executor, then preseeds it as the deployer with
    ///      `PreseedLib`'s amounts.
    function _deployMarket(
        Accounts memory a,
        ProtocolAddresses memory p,
        MarketDeployConfig memory c,
        ActivationMotionConfig memory activation
    ) private returns (MarketDeploymentResult memory d) {
        vm.startBroadcast(a.deployerKey);
        d = MarketDeployer.deployMarket(p, c);
        vm.stopBroadcast();

        ActivationCall[] memory calls = MarketDeployer.activationCalls(p, d, activation);
        vm.startBroadcast(a.executorKey);
        for (uint256 i; i < calls.length; ++i) {
            (bool ok, bytes memory reason) = calls[i].target.call(calls[i].data);
            if (!ok) {
                assembly {
                    revert(add(reason, 32), mload(reason))
                }
            }
        }
        vm.stopBroadcast();

        _preseed(a, p, d);
    }

    /// @dev The motion's preseed by `PreseedLib`, as the deployer, which first mints or wraps the loan assets it lacks.
    function _preseed(Accounts memory a, ProtocolAddresses memory p, MarketDeploymentResult memory d) private {
        address loan = d.params.loanToken;
        uint256 required = PreseedLib.marketAssets() + PreseedLib.vaultAssets(IERC4626(d.vault));
        uint256 balance = IERC20(loan).balanceOf(a.deployer);

        vm.startBroadcast(a.deployerKey);
        if (balance < required) {
            if (loan.codehash == keccak256(type(MockWETH).runtimeCode)) {
                MockWETH(payable(loan)).deposit{value: required - balance}();
            } else {
                MockERC20(loan).mint(a.deployer, required - balance);
            }
        }
        PreseedLib.seed(IMorpho(p.core), d.params, IERC4626(d.vault));
        vm.stopBroadcast();
    }

    /// @dev The protocol of `factory`, from its immutables and the IRM router's manager, with the two IRM contracts
    ///      that the factory does not hold.
    function _protocolOf(address factory, address adaptiveCurveIrm, address irmConfigFactory)
        private
        view
        returns (ProtocolAddresses memory p)
    {
        LidoLendMarketFactory f = LidoLendMarketFactory(factory);
        p.chainId = block.chainid;
        p.core = f.LIDO_LEND();
        p.factory = factory;
        p.ownerFacade = address(f.LIDO_LEND_OWNER());
        p.irmRouter = address(f.IRM_ROUTER());
        p.adaptiveCurveIrm = adaptiveCurveIrm;
        p.irmConfigFactory = irmConfigFactory;
        p.dashboard = f.RISK_STEWARD_DASHBOARD();
        p.circuitBreaker = f.CIRCUIT_BREAKER();
        p.resealManager = f.RESEAL_MANAGER();
        p.agent = f.ADMIN();
        p.executor = IDeploymentManager(p.irmRouter).manager();
    }

    function _logAccounts(Accounts memory a) private pure {
        console2.log("deployer           :", a.deployer);
        console2.log("agent              :", a.agent);
        console2.log("executor           :", a.executor);
        console2.log("resealManager      :", a.resealManager);
        console2.log("riskSteward        :", a.riskSteward);
        console2.log("pauser             :", a.pauser);
    }

    function _logProtocol(LocalDeployment memory d) private pure {
        console2.log("core               :", d.protocol.core);
        console2.log("factory            :", d.protocol.factory);
        console2.log("ownerFacade        :", d.protocol.ownerFacade);
        console2.log("irmRouter          :", d.protocol.irmRouter);
        console2.log("adaptiveCurveIrm   :", d.protocol.adaptiveCurveIrm);
        console2.log("irmConfigFactory   :", d.protocol.irmConfigFactory);
        console2.log("dashboard          :", d.protocol.dashboard);
        console2.log("circuitBreaker     :", d.protocol.circuitBreaker);
        console2.log("morphoExitBook     :", d.exitBooks.morpho);
        console2.log("erc4626ExitBook    :", d.exitBooks.erc4626);
        console2.log("weth               :", d.weth);
        console2.log("stEth              :", d.stEth);
        console2.log("wstEth             :", d.wstEth);
        console2.log("bundler            :", d.bundler.bundler);
        console2.log("generalAdapter     :", d.bundler.generalAdapter);
        console2.log("vaultAdapter       :", d.bundler.vaultAdapter);
    }

    function _logMarket(MarketDeploymentResult memory d) private pure {
        console2.log("oracle             :", d.params.oracle);
        console2.log("guardianSignals    :", d.guardianSignals);
        console2.log("irmConfig          :", d.irmConfig);
        console2.log("controller         :", d.controller);
        console2.log("vault              :", d.vault);
        console2.log("marketId           :");
        console2.logBytes32(Id.unwrap(d.id));
    }
}
