// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {Test} from "forge-std/Test.sol";
import {IAccessControlEnumerable} from "@openzeppelin/contracts/access/extensions/IAccessControlEnumerable.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {ILidoLend} from "@lido-lend/src/interfaces/ILidoLend.sol";
import {Id, MarketParams} from "@lido-lend/src/interfaces/IMorpho.sol";
import {IOracle} from "@lido-lend/src/interfaces/IOracle.sol";

import {GuardianSignals} from "../../src/GuardianSignals.sol";
import {LidoLendMarketController} from "../../src/controllers/LidoLendMarketController.sol";
import {Erc4626ExitBook} from "../../src/periphery/Erc4626ExitBook.sol";
import {ExitBookBase} from "../../src/periphery/ExitBookBase.sol";
import {IRiskStewardDashboard} from "../../src/interfaces/IRiskStewardDashboard.sol";
import {OssifiableProxy} from "../../src/proxy/OssifiableProxy.sol";
import {CollateralActivationConfig} from "../../src/types/CollateralActivationTypes.sol";
import {SettlementConfig} from "../../src/types/SettlementTypes.sol";
import {DeployLocal} from "../../script/DeployLocal.s.sol";
import {MarketDeployConfig, MarketDeploymentResult} from "../../script/lib/MarketDeployer.sol";
import {ProtocolDeployer} from "../../script/lib/ProtocolDeployer.sol";
import {DeployWethWstethMainnet} from "../../script/deploy/mainnet/markets/DeployWethWstethMainnet.s.sol";
import {MockERC20} from "../setup/Mocks.sol";
import {PreseedLib} from "../setup/PreseedLib.sol";

interface IReadPauser {
    function getPauser(address pausable) external view returns (address);
}

interface IReadIrmRoute {
    function marketIrm(bytes32 id) external view returns (address);
}

interface IGeneralAdapterView {
    function BUNDLER3() external view returns (address);
    function WRAPPED_NATIVE() external view returns (address);
    function WST_ETH() external view returns (address);
    function ST_ETH() external view returns (address);
}

interface ICircuitBreakerView {
    function ADMIN() external view returns (address);
}

/// @notice `DeployLocal` builds the local stack through the production deploy code, on the mainnet scripts'
///         parameters, with every role on its own anvil account.
contract DeployLocalTest is Test {
    DeployLocal internal local;
    DeployLocal.Accounts internal a;
    DeployWethWstethMainnet internal mainnet;

    function setUp() external {
        local = new DeployLocal();
        a = local.accounts();
        mainnet = new DeployWethWstethMainnet();
        vm.deal(a.deployer, 100 ether);
    }

    function test_accounts_areDistinctAnvilAccounts() external view {
        address[6] memory all = [a.deployer, a.agent, a.executor, a.resealManager, a.riskSteward, a.pauser];
        for (uint256 i; i < all.length; ++i) {
            for (uint256 j = i + 1; j < all.length; ++j) {
                assertTrue(all[i] != all[j], "distinct");
            }
        }
        // Anvil's first default account.
        assertEq(a.deployer, 0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266, "deployer");
        assertEq(vm.addr(a.deployerKey), a.deployer, "deployer key");
        assertEq(vm.addr(a.executorKey), a.executor, "executor key");
    }

    function test_run_deploysTheActivatedAndPreseededMarket() external {
        DeployLocal.LocalDeployment memory d = local.run();
        MarketDeploymentResult memory m = d.market;
        ILidoLend core = ILidoLend(d.protocol.core);

        assertEq(d.protocol.agent, a.agent, "agent");
        assertEq(d.protocol.executor, a.executor, "executor");
        assertEq(d.protocol.resealManager, a.resealManager, "resealManager");
        assertEq(ICircuitBreakerView(d.protocol.circuitBreaker).ADMIN(), a.executor, "circuitBreaker admin");

        assertTrue(core.market(m.id).lastUpdate != 0, "created");
        assertEq(core.marketController(m.id), m.controller, "controller");
        assertEq(core.market(m.id).fee, mainnet.getActivationMotionConfig().fee, "fee");
        assertEq(IReadIrmRoute(d.protocol.irmRouter).marketIrm(Id.unwrap(m.id)), d.protocol.adaptiveCurveIrm, "route");
        assertEq(IReadPauser(d.protocol.circuitBreaker).getPauser(m.controller), a.pauser, "pauser");
        assertTrue(IRiskStewardDashboard(d.protocol.dashboard).isMarketSteward(m.id, a.riskSteward), "steward");

        assertEq(
            core.position(m.id, PreseedLib.RECIPIENT).supplyShares, PreseedLib.MIN_DEAD_DEPOSIT_SHARES, "core seed"
        );
        assertGe(IERC4626(m.vault).balanceOf(PreseedLib.RECIPIENT), PreseedLib.MIN_DEAD_DEPOSIT_SHARES, "vault seed");
    }

    /// @dev The local market is mainnet WETH/wstETH's config with local tokens, oracle and committee.
    function test_run_marketHasTheMainnetParameters() external {
        DeployLocal.LocalDeployment memory d = local.run();
        MarketDeploymentResult memory m = d.market;
        MarketDeployConfig memory c = mainnet.getDeployConfig();
        LidoLendMarketController controller = LidoLendMarketController(m.controller);

        assertEq(m.params.loanToken, d.weth, "loan");
        assertEq(m.params.collateralToken, d.wstEth, "collateral");
        assertEq(m.params.irm, d.protocol.irmRouter, "irm");
        assertEq(m.params.lltv, c.market.lltv, "lltv");
        assertEq(controller.supplyCap(), c.market.supplyCap, "supplyCap");
        assertEq(
            abi.encode(controller.collateralActivationConfig()), abi.encode(c.market.activationConfig), "activation"
        );
        assertEq(abi.encode(controller.settlementConfig()), abi.encode(c.market.settlementConfig), "settlement");
        assertEq(IERC20Metadata(m.vault).name(), c.wrapper.name, "vault name");
        assertEq(IERC20Metadata(m.vault).symbol(), c.wrapper.symbol, "vault symbol");
        GuardianSignals guardians = GuardianSignals(m.guardianSignals);
        (address[] memory members,) = guardians.getGuardians();
        assertEq(members.length, 1, "guardians");
        assertEq(members[0], a.riskSteward, "guardian");
        assertEq(guardians.getQuorum(), c.committee.quorum, "quorum");
        assertEq(guardians.getSuspectWindow(), c.committee.suspectWindow, "suspectWindow");
    }

    /// @dev The market's roles and proxy admins are the factory's production assignment over the local accounts.
    function test_run_marketRolesAndProxyAdmins() external {
        DeployLocal.LocalDeployment memory d = local.run();
        MarketDeploymentResult memory m = d.market;
        LidoLendMarketController controller = LidoLendMarketController(m.controller);
        GuardianSignals guardians = GuardianSignals(m.guardianSignals);

        _assertMembers(m.controller, controller.DEFAULT_ADMIN_ROLE(), _one(a.agent));
        _assertMembers(m.controller, controller.FREEZER_ROLE(), _one(d.protocol.dashboard));
        _assertMembers(m.controller, controller.MANAGER_ROLE(), _two(d.protocol.ownerFacade, d.protocol.dashboard));
        _assertMembers(m.controller, controller.PAUSER_ROLE(), _two(d.protocol.circuitBreaker, a.resealManager));
        _assertMembers(m.controller, controller.RESUMER_ROLE(), _one(a.resealManager));
        _assertMembers(m.controller, controller.UNFREEZER_ROLE(), _one(d.protocol.ownerFacade));
        _assertMembers(m.guardianSignals, guardians.DEFAULT_ADMIN_ROLE(), _one(a.agent));
        _assertMembers(m.guardianSignals, guardians.MANAGER_ROLE(), _one(d.protocol.ownerFacade));
        _assertMembers(m.guardianSignals, guardians.ACCESS_RESTORER_ROLE(), _one(d.protocol.ownerFacade));
        _assertMembers(m.guardianSignals, guardians.ACCESS_LIMITER_ROLE(), new address[](0));

        address[5] memory proxies = [m.controller, m.vault, m.guardianSignals, m.params.oracle, d.protocol.core];
        for (uint256 i; i < proxies.length; ++i) {
            assertEq(OssifiableProxy(payable(proxies[i])).proxy__getAdmin(), a.agent, "proxy admin");
        }
        assertEq(OssifiableProxy(payable(d.protocol.irmRouter)).proxy__getAdmin(), a.agent, "router proxy admin");
    }

    /// @dev The exit books' roles are mainnet's over the local accounts, the risk steward pausing, and neither allows
    ///      the market, as on mainnet.
    function test_run_exitBooks() external {
        DeployLocal.LocalDeployment memory d = local.run();
        ExitBookBase[2] memory books = [ExitBookBase(d.exitBooks.morpho), ExitBookBase(d.exitBooks.erc4626)];
        for (uint256 i; i < books.length; ++i) {
            ExitBookBase book = books[i];
            _assertMembers(address(book), book.DEFAULT_ADMIN_ROLE(), _one(a.agent));
            _assertMembers(address(book), book.ALLOWLIST_MANAGER_ROLE(), _one(a.executor));
            _assertMembers(address(book), book.PAUSER_ROLE(), _one(a.riskSteward));
            _assertMembers(address(book), book.RESUMER_ROLE(), new address[](0));
            _assertMembers(address(book), book.FEE_MANAGER_ROLE(), new address[](0));
        }
        assertFalse(Erc4626ExitBook(d.exitBooks.erc4626).isVaultAllowed(IERC4626(d.market.vault)), "vault allowed");
    }

    function test_run_bundlerOverTheLocalTokens() external {
        DeployLocal.LocalDeployment memory d = local.run();
        IGeneralAdapterView adapter = IGeneralAdapterView(d.bundler.generalAdapter);
        assertEq(adapter.BUNDLER3(), d.bundler.bundler, "general adapter bundler");
        assertEq(adapter.WRAPPED_NATIVE(), d.weth, "weth");
        assertEq(adapter.WST_ETH(), d.wstEth, "wstEth");
        assertEq(adapter.ST_ETH(), d.stEth, "stEth");
        assertEq(IGeneralAdapterView(d.bundler.vaultAdapter).BUNDLER3(), d.bundler.bundler, "vault adapter bundler");
    }

    /// @dev `createMarket` adds an activated and preseeded market on a new token; the same arguments again add another
    ///      market over its own oracle and guardian registry.
    function test_createMarket_addsASecondMarket() external {
        DeployLocal.LocalDeployment memory d = local.run();
        address loan = local.deployToken("USDC", 6);
        MarketDeploymentResult memory m = local.createMarket(
            d.protocol.factory,
            d.protocol.adaptiveCurveIrm,
            d.protocol.irmConfigFactory,
            loan,
            d.wstEth,
            4000e24,
            0.86e18,
            1e12
        );
        ILidoLend core = ILidoLend(d.protocol.core);

        assertTrue(core.market(m.id).lastUpdate != 0, "created");
        assertTrue(Id.unwrap(m.id) != Id.unwrap(d.market.id), "new id");
        assertTrue(m.guardianSignals != d.market.guardianSignals, "own guardians");
        MarketParams memory params = core.idToMarketParams(m.id);
        assertEq(params.loanToken, loan, "loan");
        assertEq(params.collateralToken, d.wstEth, "collateral");
        assertEq(params.lltv, 0.86e18, "lltv");
        assertEq(IOracle(params.oracle).price(), 4000e24, "oracle price");
        assertEq(LidoLendMarketController(m.controller).supplyCap(), 1e12, "supplyCap");
        assertEq(IERC20Metadata(m.vault).symbol(), "lendUSDCwstETH", "vault symbol");
        assertEq(IERC4626(m.vault).asset(), loan, "asset");
        assertEq(core.position(m.id, PreseedLib.RECIPIENT).supplyShares, PreseedLib.MIN_DEAD_DEPOSIT_SHARES, "seed");
        assertEq(IReadPauser(d.protocol.circuitBreaker).getPauser(m.controller), a.pauser, "pauser");

        MarketDeploymentResult memory again = local.createMarket(
            d.protocol.factory,
            d.protocol.adaptiveCurveIrm,
            d.protocol.irmConfigFactory,
            loan,
            d.wstEth,
            4000e24,
            0.86e18,
            1e12
        );
        assertTrue(Id.unwrap(again.id) != Id.unwrap(m.id), "repeat: new id");
        assertTrue(again.guardianSignals != m.guardianSignals, "repeat: own guardians");
        assertTrue(core.market(again.id).lastUpdate != 0, "repeat: created");
    }

    function test_createMarket_keepsTheConfigTokenCountsInEachTokensDecimals() external {
        DeployLocal.LocalDeployment memory d = local.run();
        address loan = local.deployToken("USDC", 6);
        address collateral = local.deployToken("TBILL", 8);
        MarketDeploymentResult memory m = local.createMarket(
            d.protocol.factory,
            d.protocol.adaptiveCurveIrm,
            d.protocol.irmConfigFactory,
            loan,
            collateral,
            1e34,
            0.86e18,
            1e12
        );
        // the WETH/wstETH config's amounts are of 18-decimal tokens: the collateral's here have 8, the loan's 6
        MarketDeployConfig memory c = mainnet.getDeployConfig();
        LidoLendMarketController controller = LidoLendMarketController(m.controller);
        CollateralActivationConfig memory activation = controller.collateralActivationConfig();
        assertEq(activation.maxDelayInflow, c.market.activationConfig.maxDelayInflow / 1e10, "maxDelayInflow");
        assertEq(activation.minDepositAmount, c.market.activationConfig.minDepositAmount / 1e10, "minDepositAmount");
        assertEq(
            activation.minActivationAmount, c.market.activationConfig.minActivationAmount / 1e10, "minActivationAmount"
        );
        assertEq(activation.minActivationDelay, c.market.activationConfig.minActivationDelay, "minActivationDelay");
        SettlementConfig memory settlement = controller.settlementConfig();
        assertEq(settlement.sliceFloorAssets, c.market.settlementConfig.sliceFloorAssets / 1e12, "sliceFloorAssets");
        assertEq(
            settlement.fullCutBelowCollateral,
            c.market.settlementConfig.fullCutBelowCollateral / 1e10,
            "fullCutBelowCollateral"
        );
        assertEq(settlement.sliceFloorBps, c.market.settlementConfig.sliceFloorBps, "sliceFloorBps");

        // 100 collateral tokens: above the minimum deposit, below the delayed inflow cap
        address borrower = makeAddr("borrower");
        MockERC20(collateral).mint(borrower, 100e8);
        vm.startPrank(borrower);
        IERC20(collateral).approve(d.protocol.core, 100e8);
        ILidoLend(d.protocol.core).supplyCollateral(m.params, 100e8, borrower, "");
        vm.stopPrank();
        assertEq(IERC20(collateral).balanceOf(borrower), 0, "deposited");
    }

    function testRevert_otherChain() external {
        vm.chainId(1);
        vm.expectRevert(abi.encodeWithSelector(ProtocolDeployer.UnexpectedChainId.selector, 31337, 1));
        local.run();
        vm.expectRevert(abi.encodeWithSelector(ProtocolDeployer.UnexpectedChainId.selector, 31337, 1));
        local.deployToken("TKN", 18);
        vm.expectRevert(abi.encodeWithSelector(ProtocolDeployer.UnexpectedChainId.selector, 31337, 1));
        local.createMarket(address(0), address(0), address(0), address(0), address(0), 1e36, 0.86e18, 0);
    }

    function _assertMembers(address target, bytes32 role, address[] memory expected) private view {
        IAccessControlEnumerable acl = IAccessControlEnumerable(target);
        assertEq(acl.getRoleMemberCount(role), expected.length, "role member count");
        for (uint256 i; i < expected.length; ++i) {
            assertTrue(acl.hasRole(role, expected[i]), "role member");
        }
    }

    function _one(address x) private pure returns (address[] memory r) {
        r = new address[](1);
        r[0] = x;
    }

    function _two(address x, address y) private pure returns (address[] memory r) {
        r = new address[](2);
        r[0] = x;
        r[1] = y;
    }
}
