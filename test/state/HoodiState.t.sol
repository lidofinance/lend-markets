// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {LidoLend} from "@lido-lend/src/LidoLend.sol";
import {Id, MarketParams} from "@lido-lend/src/interfaces/IMorpho.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

import {GuardianSignals} from "../../src/GuardianSignals.sol";
import {LidoLendERC4626} from "../../src/LidoLendERC4626.sol";
import {LidoLendMarketController} from "../../src/controllers/LidoLendMarketController.sol";
import {CentrifugeNavOracle} from "../../src/oracle/CentrifugeNavOracle.sol";
import {TrailingAnchorOracleBase} from "../../src/oracle/TrailingAnchorOracleBase.sol";
import {UsdyStableOracle} from "../../src/oracle/UsdyStableOracle.sol";
import {WstEthRateOracle} from "../../src/oracle/WstEthRateOracle.sol";
import {Erc4626ExitBook} from "../../src/periphery/Erc4626ExitBook.sol";
import {LidoLendOwner} from "../../src/periphery/LidoLendOwner.sol";
import {MorphoExitBook} from "../../src/periphery/MorphoExitBook.sol";
import {RiskStewardDashboard} from "../../src/periphery/RiskStewardDashboard.sol";
import {CollateralActivationConfig} from "../../src/types/CollateralActivationTypes.sol";
import {SettlementConfig} from "../../src/types/SettlementTypes.sol";

import {IAdaptiveCurveIrmViews, ICircuitBreakerViews, IIrmRouterViews, LendStateSpec} from "./LendStateSpec.sol";
import {Range, exactly, list, moves} from "./StateSpec.sol";

/// @notice Hoodi's expected current state: the protocol, its Exit Books and its five markets. WETH/wstETH is
///         activated by its motion; USDT/USDY and USDC/USDY are deployed and not created; USDC/deJAAA and USDC/deJTRSY
///         are activated by motions 476 and 477.
///         `setUp` first enacts the motions in `script/motions/hoodi/pending/`, so the suite checks the state after
///         them. Updated with each change of that state.
///         `forge build && forge test --match-path test/state/HoodiState.t.sol --fork-url <hoodi rpc> -vv`.
contract HoodiState is LendStateSpec {
    struct Protocol {
        address core;
        address ownerFacade;
        address irmRouter;
        address adaptiveCurveIrm;
        address dashboard;
        address circuitBreaker;
        address resealManager;
        address agent;
        address executor;
    }

    struct ExitBooks {
        address morpho;
        address erc4626;
    }

    struct Implementations {
        address core;
        address irmRouter;
        address guardianSignals;
        address marketController;
        address vault;
    }

    struct Committees {
        address riskSteward;
        address pauser;
        address guardian;
        address guardianSafe;
    }

    struct Tokens {
        address weth;
        address wstEth;
        address usdt;
        address usdc;
        address dejaaa;
        address dejtrsy;
    }

    struct Feeds {
        address usdy;
        address usdtUsd;
        address usdcUsd;
        address dejaaaVault;
        address dejtrsyVault;
    }

    struct Market {
        Id id;
        address oracle;
        address oracleImpl;
        address controller;
        address vault;
        address irmConfig;
        address guardianSignals;
    }

    Protocol internal protocol;
    ExitBooks internal exitBooks;
    Implementations internal implementations;
    Committees internal committees;
    Tokens internal tokens;
    Feeds internal feeds;
    /// @dev The GuardianSignals of the WETH/wstETH, USDT/USDY and USDC/USDY markets.
    address internal guardianSignals;
    /// @dev The GuardianSignals of the USDC/deJAAA and USDC/deJTRSY markets.
    address internal dejGuardianSignals;
    Market internal wethWstethMarket;
    Market internal usdtUsdyMarket;
    Market internal usdcUsdyMarket;
    Market internal usdcDejaaaMarket;
    Market internal usdcDejtrsyMarket;

    function setUp() public {
        if (block.chainid != 560048) vm.skip(true, "a Hoodi fork: --fork-url <hoodi rpc>");
        header("hoodi");
        _enactPendingMotions("hoodi");
        protocol = Protocol({
            core: named(0x78d3262E82A35d290507bCF9B4834735DdA6b854, "protocol.core"),
            ownerFacade: named(0x5B2BdE06288a5db7289C028Fd4C8C175B5E3985B, "protocol.ownerFacade"),
            irmRouter: named(0x88b624325385B3db69Db73A65DAdbaa15DE4406d, "protocol.irmRouter"),
            adaptiveCurveIrm: named(0x781f04920A82504B5AE13E02678dFc696eCca892, "protocol.adaptiveCurveIrm"),
            dashboard: named(0xc249abf58AC31dDEB3C715d7B395119aeeF729d1, "protocol.dashboard"),
            circuitBreaker: named(0x3d7f98a7aDa46DB97C100f09746bf3A0Ff4BE192, "protocol.circuitBreaker"),
            resealManager: named(0x05172CbCDb7307228F781436b327679e4DAE166B, "protocol.resealManager"),
            agent: named(0x0534aA41907c9631fae990960bCC72d75fA7cfeD, "protocol.agent"),
            executor: named(0x79a20FD0FA36453B2F45eAbab19bfef43575Ba9E, "protocol.executor")
        });
        exitBooks = ExitBooks({
            morpho: named(0xE626f019B04930fd0992A524FbE162695E99644D, "exitBooks.morpho"),
            erc4626: named(0xc0DB4417ee3F4510fa60eabFEfC0227e5a1CF127, "exitBooks.erc4626")
        });
        implementations = Implementations({
            core: named(0x82Eb06AE9259e084ef0c2a8Ce2E02a6C8c260d44, "implementations.core"),
            irmRouter: named(0xBcf75a605d09e3D31d1BCe9f5Fa3552C58271B28, "implementations.irmRouter"),
            guardianSignals: named(0x57Fc097F8235Fd17343f66e1855AF2Ae96452553, "implementations.guardianSignals"),
            marketController: named(0x115C265127A60e32b8EBF235caE88289D4315156, "implementations.marketController"),
            vault: named(0x236a99c185C7F1edB1FfB0efD2AaD20050A20eD7, "implementations.vault")
        });
        committees = Committees({
            riskSteward: named(0xe65b86bB03Bd1B11BF39C6d87060c7A52236988D, "committees.riskSteward"),
            pauser: named(0x8223d372898CA8f185F24b5EDA373FDaea16B1c6, "committees.pauser"),
            guardian: named(0xe9bFDBB915b734D10aA53B3838371F67a7704102, "committees.guardian"),
            guardianSafe: named(0xA6b2dbCCE7895347A62b4409d29bA7ce29A74655, "committees.guardianSafe")
        });
        tokens = Tokens({
            weth: named(0xE69a5c6dd88cA798b93c3C92fc50c51Fd5305eB4, "tokens.weth"),
            wstEth: named(0x7E99eE3C66636DE415D2d7C880938F2f40f94De4, "tokens.wstEth"),
            usdt: named(0x64f1904d1b419c6889BDf3238e31A138E258eA68, "tokens.usdt"),
            usdc: named(0x97bb030B93faF4684eAC76bA0bf3be5ec7140F36, "tokens.usdc"),
            dejaaa: named(0x0ba05B26aC55EFD70acE6fd1a02a01750d6FD8cc, "tokens.dejaaa"),
            dejtrsy: named(0x858e4D29a1B893bE2B9F0803C2Fc33e28e476f7a, "tokens.dejtrsy")
        });
        feeds = Feeds({
            usdy: named(0xd6237FecDF9C1D9b023A5205C17549E3037EeEec, "feeds.usdy"),
            usdtUsd: named(0xeC3785b13b21c226D66B5bC2E82BB2f4226f715e, "feeds.usdtUsd"),
            usdcUsd: named(0x9d156F7F5ed1fEbDc4996CAA835CD964A10bd650, "feeds.usdcUsd"),
            dejaaaVault: named(0xD2568959a101C00562af65067b89b3d919b27F94, "feeds.dejaaaVault"),
            dejtrsyVault: named(0x7D3C1F3dCffAf3b9D7569F6FFe17039b5D4b6800, "feeds.dejtrsyVault")
        });
        guardianSignals = named(0xF46eB3bf7783825B0ffb5f532C148A261Ec518a9, "guardianSignals");
        dejGuardianSignals = named(0x576d79cCBe808Ff0d3DA94D1dCb6bf7b24b7B97f, "dejGuardianSignals");
        wethWstethMarket = Market({
            id: Id.wrap(0x6a1c794db6232d046223fa809c14c59be90eedeb58ba10b9ee00d36e5b8f2f35),
            oracle: named(0x2ae747342805632E4909c1230AC2124937074545, "wethWsteth.oracle"),
            oracleImpl: named(0x859c6823Ec7746B1B470b755B2AAc103CB793B69, "wethWsteth.oracle.impl"),
            controller: named(0x567032366c3Ccc84Af77647fffb3e7a00B8b3008, "wethWsteth.controller"),
            vault: named(0xA5597eF950A9BAA5e00f7138E0fdC9F8bA5a43eE, "wethWsteth.vault"),
            irmConfig: named(0xe01a9F7FB41B7557f00Db1B485bb51cda1A2a003, "wethWsteth.irmConfig"),
            guardianSignals: guardianSignals
        });
        usdtUsdyMarket = Market({
            id: Id.wrap(0x860960f21264e07a94a3f77295952ac3be97bcbece961dd7e22e8da847ddc1f9),
            oracle: named(0x53D670DD018A09Af8BfBAdD9817E383fDdf2fb27, "usdtUsdy.oracle"),
            oracleImpl: named(0x32f290ff3666288d6fA6B9bADC60F0e5457668D7, "usdtUsdy.oracle.impl"),
            controller: named(0xa868D126231D32CE6e930c59E9a279f13b0D2BFe, "usdtUsdy.controller"),
            vault: named(0x823D546AD911fbC6305588448eae9EC794E7AC29, "usdtUsdy.vault"),
            irmConfig: 0x611401E778143B4f7BAA816F49FF5A4A35cf2101,
            guardianSignals: guardianSignals
        });
        usdcUsdyMarket = Market({
            id: Id.wrap(0x30f38864da6d3e8527220bb16de06dd27e8f6eda8ca202a5dd334d9f1dbdd938),
            oracle: named(0x323b989e0056388A1207823bde6706cF3266A8B4, "usdcUsdy.oracle"),
            oracleImpl: named(0x4Bc9C3a51D2BF5D99Fc3bfaF998CC780aF2c8488, "usdcUsdy.oracle.impl"),
            controller: named(0x5BFA5af36D4f102650EE4FeCcB16bba3ccefE06e, "usdcUsdy.controller"),
            vault: named(0xCa29509BCF7D123009e1870F527437D79846F733, "usdcUsdy.vault"),
            irmConfig: 0x611401E778143B4f7BAA816F49FF5A4A35cf2101,
            guardianSignals: guardianSignals
        });
        usdcDejaaaMarket = Market({
            id: Id.wrap(0x81570639c5d3923684238c6f55110e9ce46b5b59097560ca37432d188f54401f),
            oracle: named(0xc6F2a2b48187167058D85cF8782Db8449c603eEe, "usdcDejaaa.oracle"),
            oracleImpl: named(0x3B91FF67fDC6cb27CfF8ef0a7e47EfFE82b44136, "usdcDejaaa.oracle.impl"),
            controller: named(0x4FcA79FA545bFE66f84957675E3D26a42a4C0Bcc, "usdcDejaaa.controller"),
            vault: named(0x939AD2d08985E4Ba3D089897d0694740973Fb0A9, "usdcDejaaa.vault"),
            irmConfig: 0x60871ADFD0C5D364ecb7a6375EaAbf0C9c1FCe55,
            guardianSignals: dejGuardianSignals
        });
        usdcDejtrsyMarket = Market({
            id: Id.wrap(0x42f25dace2f1190febf7b308acb952eeaf708d7d158ee85bbb89079ce0d54e4a),
            oracle: named(0x0E72534C88AdE58a8B7f238776FFCa58976d5257, "usdcDejtrsy.oracle"),
            oracleImpl: named(0x837E1DA7c0AbAb8601cc53057DfD7833090cbdbC, "usdcDejtrsy.oracle.impl"),
            controller: named(0x0cCa1ee02b2B96A82e6Db25CE8545074A2B343b8, "usdcDejtrsy.controller"),
            vault: named(0x83e7517160E7Af0e9AA1728D1b863268Eb16d8A1, "usdcDejtrsy.vault"),
            irmConfig: 0x66F2351c03eFF5C8d56C535369088e644203FBD9,
            guardianSignals: dejGuardianSignals
        });
    }

    // ---
    // PROTOCOL
    // ---

    function test_core() public checks("core", "LidoLend", protocol.core) {
        LidoLend core = LidoLend(protocol.core);

        ossifiableProxy({admin: protocol.agent, implementation: implementations.core});

        expect(core.owner, protocol.ownerFacade);
        expect(core.feeRecipient, protocol.agent);
        expect(core.isInitialized, true);
        expect(core.isIrmEnabled, protocol.irmRouter, true);
        expect(core.isLltvEnabled, 0.95 ether, true);
        expect(core.isLltvEnabled, 0.94e18, true);
        expect(core.isLltvEnabled, 0.965e18, true);
        expect(
            core.idToMarketParams,
            wethWstethMarket.id,
            MarketParams({
                loanToken: tokens.weth,
                collateralToken: tokens.wstEth,
                oracle: wethWstethMarket.oracle,
                irm: protocol.irmRouter,
                lltv: 0.95 ether
            })
        );
        expect(
            core.idToMarketParams, usdtUsdyMarket.id, MarketParams(address(0), address(0), address(0), address(0), 0)
        );
        expect(
            core.idToMarketParams, usdcUsdyMarket.id, MarketParams(address(0), address(0), address(0), address(0), 0)
        );
        expect(
            core.idToMarketParams,
            usdcDejaaaMarket.id,
            MarketParams({
                loanToken: tokens.usdc,
                collateralToken: tokens.dejaaa,
                oracle: usdcDejaaaMarket.oracle,
                irm: protocol.irmRouter,
                lltv: 0.94e18
            })
        );
        expect(
            core.idToMarketParams,
            usdcDejtrsyMarket.id,
            MarketParams({
                loanToken: tokens.usdc,
                collateralToken: tokens.dejtrsy,
                oracle: usdcDejtrsyMarket.oracle,
                irm: protocol.irmRouter,
                lltv: 0.965e18
            })
        );
        expect(core.isSettlementEnabled, wethWstethMarket.id, true);
        expect(core.isSettlementEnabled, usdtUsdyMarket.id, false);
        expect(core.isSettlementEnabled, usdcUsdyMarket.id, false);
        expect(core.isSettlementEnabled, usdcDejaaaMarket.id, true);
        expect(core.isSettlementEnabled, usdcDejtrsyMarket.id, true);
        expect(core.market, wethWstethMarket.id, [moves(), moves(), moves(), moves(), moves(), exactly(0)]);
        expect(core.market, usdtUsdyMarket.id, [exactly(0), exactly(0), exactly(0), exactly(0), exactly(0), exactly(0)]);
        expect(core.market, usdcUsdyMarket.id, [exactly(0), exactly(0), exactly(0), exactly(0), exactly(0), exactly(0)]);
        expect(core.market, usdcDejaaaMarket.id, [moves(), moves(), moves(), moves(), moves(), exactly(0.01e18)]);
        expect(core.market, usdcDejtrsyMarket.id, [moves(), moves(), moves(), moves(), moves(), exactly(0.01e18)]);
        expect(core.marketController, wethWstethMarket.id, wethWstethMarket.controller);
        expect(core.marketController, usdtUsdyMarket.id, address(0));
        expect(core.marketController, usdcUsdyMarket.id, address(0));
        expect(core.marketController, usdcDejaaaMarket.id, usdcDejaaaMarket.controller);
        expect(core.marketController, usdcDejtrsyMarket.id, usdcDejtrsyMarket.controller);

        skip(core.DOMAIN_SEPARATOR.selector);
        skip(core.extSloads.selector);
        skip(core.isAuthorized.selector);
        skip(core.nonce.selector);
        skip(core.position.selector);
    }

    function test_ownerFacade() public checks("ownerFacade", "LidoLendOwner", protocol.ownerFacade) {
        LidoLendOwner owner = LidoLendOwner(protocol.ownerFacade);

        expect(owner.LIDO_LEND, protocol.core);

        roles(owner.DEFAULT_ADMIN_ROLE, protocol.agent);
        roles(owner.FEE_MANAGER_ROLE, protocol.executor);
        roles(owner.GUARDIAN_MANAGER_ROLE, protocol.executor);
        roles(owner.MARKET_CREATOR_ROLE, protocol.executor);
        roles(owner.MARKET_MANAGER_ROLE, protocol.executor);

        skip(owner.supportsInterface.selector);
    }

    function test_guardianSignals() public checks("guardianSignals", "GuardianSignals", guardianSignals) {
        _guardianSignals(guardianSignals);
    }

    function test_dejGuardianSignals() public checks("dejGuardianSignals", "GuardianSignals", dejGuardianSignals) {
        _guardianSignals(dejGuardianSignals);
    }

    function _guardianSignals(address registry) internal {
        GuardianSignals g = GuardianSignals(registry);

        ossifiableProxy({admin: protocol.agent, implementation: implementations.guardianSignals});

        expect(g.getGuardianCount, 2);
        expect(g.getQuorum, 1);
        expect(g.getSuspectWindow, 1 days);
        expect(g.isGuardian, committees.guardian, true);
        expect(g.isGuardian, committees.guardianSafe, true);

        roles(g.ACCESS_LIMITER_ROLE);
        roles(g.ACCESS_RESTORER_ROLE, protocol.ownerFacade);
        roles(g.DEFAULT_ADMIN_ROLE, protocol.agent);
        roles(g.MANAGER_ROLE, protocol.ownerFacade);

        skip(g.MAX_GUARDIANS_COUNT.selector);
        skip(g.MAX_SUSPECT_WINDOW.selector);
        skip(g.getDelegate.selector);
        skip(g.getFlaggedBy.selector);
        skip(g.getGuardians.selector);
        skip(g.getHeartbeat.selector);
        skip(g.getHeartbeats.selector);
        skip(g.getOpinion.selector);
        skip(g.getQuorumFrontier.selector);
        skip(g.getSuspectedBy.selector);
        skip(g.isBanned.selector);
        skip(g.supportsInterface.selector);
    }

    function test_circuitBreaker() public checks("circuitBreaker", "CircuitBreaker", protocol.circuitBreaker) {
        ICircuitBreakerViews cb = ICircuitBreakerViews(protocol.circuitBreaker);

        expect(cb.ADMIN, protocol.executor);
        expect(cb.MAX_HEARTBEAT_INTERVAL, 1095 days);
        expect(cb.MAX_PAUSE_DURATION, 60 days);
        expect(cb.MIN_HEARTBEAT_INTERVAL, 30 days);
        expect(cb.MIN_PAUSE_DURATION, 1 minutes);
        expect(cb.getPausableCount, committees.pauser, 3);
        expect(cb.getPauser, wethWstethMarket.controller, committees.pauser);
        expect(cb.getPauser, usdtUsdyMarket.controller, address(0));
        expect(cb.getPauser, usdcUsdyMarket.controller, address(0));
        expect(cb.getPauser, usdcDejaaaMarket.controller, committees.pauser);
        expect(cb.getPauser, usdcDejtrsyMarket.controller, committees.pauser);
        expect(cb.heartbeatInterval, 365 days);
        expect(cb.isPauserLive, committees.pauser, true);
        expect(cb.pauseDuration, 5 minutes);

        skip(cb.getPausables.selector);
        skip(cb.heartbeatExpiry.selector);
    }

    function test_dashboard() public checks("dashboard", "RiskStewardDashboard", protocol.dashboard) {
        RiskStewardDashboard d = RiskStewardDashboard(protocol.dashboard);

        expect(d.LIDO_LEND, protocol.core);
        expect(d.marketStewards, wethWstethMarket.id, list(committees.riskSteward));
        expect(d.marketStewards, usdtUsdyMarket.id, list());
        expect(d.marketStewards, usdcUsdyMarket.id, list());
        expect(d.marketStewards, usdcDejaaaMarket.id, list(committees.riskSteward));
        expect(d.marketStewards, usdcDejtrsyMarket.id, list(committees.riskSteward));

        roles(d.DEFAULT_ADMIN_ROLE, protocol.agent);
        roles(d.STEWARD_ADMIN_ROLE, protocol.executor);

        skip(d.isMarketSteward.selector);
        skip(d.supportsInterface.selector);
    }

    function test_morphoExitBook() public checks("morphoExitBook", "MorphoExitBook", exitBooks.morpho) {
        MorphoExitBook b = MorphoExitBook(exitBooks.morpho);

        expect(b.MAX_REQUEST_LIFETIME, 90 days);
        expect(b.MORPHO, protocol.core);
        expect(b.feeRecipient, address(0));
        expect(b.isMarketAllowed, wethWstethMarket.id, false);
        expect(b.isMarketAllowed, usdtUsdyMarket.id, false);
        expect(b.isMarketAllowed, usdcUsdyMarket.id, false);
        expect(b.isMarketAllowed, usdcDejaaaMarket.id, false);
        expect(b.isMarketAllowed, usdcDejtrsyMarket.id, false);
        expect(b.paused, false);
        expect(b.serviceFee, 0);

        roles(b.ALLOWLIST_MANAGER_ROLE, protocol.agent, protocol.executor);
        roles(b.DEFAULT_ADMIN_ROLE, protocol.agent);
        roles(b.FEE_MANAGER_ROLE, protocol.executor);
        roles(b.PAUSER_ROLE, committees.riskSteward);
        roles(b.RECOVERER_ROLE, protocol.agent);
        roles(b.RESUMER_ROLE);

        skip(b.MAX_PRIORITY_FEE.selector);
        skip(b.MAX_SERVICE_FEE.selector);
        skip(b.getExitRequest.selector);
        skip(b.getOwnerRequestCount.selector);
        skip(b.getOwnerRequestIds.selector);
        skip(b.getRequests.selector);
        skip(b.lastRequestId.selector);
        skip(b.marketParamsOf.selector);
        skip(b.supportsInterface.selector);
    }

    function test_erc4626ExitBook() public checks("erc4626ExitBook", "Erc4626ExitBook", exitBooks.erc4626) {
        Erc4626ExitBook b = Erc4626ExitBook(exitBooks.erc4626);

        expect(b.MAX_REQUEST_LIFETIME, 90 days);
        expect(b.feeRecipient, address(0));
        expect(b.isVaultAllowed, wethWstethMarket.vault, false);
        expect(b.isVaultAllowed, usdtUsdyMarket.vault, false);
        expect(b.isVaultAllowed, usdcUsdyMarket.vault, false);
        expect(b.isVaultAllowed, usdcDejaaaMarket.vault, false);
        expect(b.isVaultAllowed, usdcDejtrsyMarket.vault, false);
        expect(b.paused, false);
        expect(b.serviceFee, 0);

        roles(b.ALLOWLIST_MANAGER_ROLE, protocol.agent, protocol.executor);
        roles(b.DEFAULT_ADMIN_ROLE, protocol.agent);
        roles(b.FEE_MANAGER_ROLE, protocol.executor);
        roles(b.PAUSER_ROLE, committees.riskSteward);
        roles(b.RECOVERER_ROLE, protocol.agent);
        roles(b.RESUMER_ROLE);

        skip(b.MAX_PRIORITY_FEE.selector);
        skip(b.MAX_SERVICE_FEE.selector);
        skip(b.getExitRequest.selector);
        skip(b.getOwnerRequestCount.selector);
        skip(b.getOwnerRequestIds.selector);
        skip(b.getRequests.selector);
        skip(b.lastRequestId.selector);
        skip(b.supportsInterface.selector);
        skip(b.vaultOf.selector);
    }

    function test_irmRouter() public checks("irmRouter", "IrmRouter", protocol.irmRouter) {
        IIrmRouterViews r = IIrmRouterViews(protocol.irmRouter);

        ossifiableProxy({admin: protocol.agent, implementation: implementations.irmRouter});

        expect(r.MORPHO, protocol.core);
        expect(r.isInitialized, true);
        expect(r.manager, protocol.executor);
        expect(r.marketIrm, wethWstethMarket.id, protocol.adaptiveCurveIrm);
        expect(r.marketIrm, usdtUsdyMarket.id, address(0));
        expect(r.marketIrm, usdcUsdyMarket.id, address(0));
        expect(r.marketIrm, usdcDejaaaMarket.id, protocol.adaptiveCurveIrm);
        expect(r.marketIrm, usdcDejtrsyMarket.id, protocol.adaptiveCurveIrm);
        expect(r.owner, protocol.agent);

        skip(r.borrowRateView.selector);
    }

    function test_adaptiveCurveIrm() public checks("adaptiveCurveIrm", "AdaptiveCurveIrm", protocol.adaptiveCurveIrm) {
        IAdaptiveCurveIrmViews irm = IAdaptiveCurveIrmViews(protocol.adaptiveCurveIrm);

        expect(irm.ROUTER, protocol.irmRouter);
        expect(irm.manager, protocol.executor);
        expect(irm.marketCurveConfig, wethWstethMarket.id, wethWstethMarket.irmConfig);
        expect(irm.marketCurveConfig, usdtUsdyMarket.id, address(0));
        expect(irm.marketCurveConfig, usdcUsdyMarket.id, address(0));
        expect(irm.marketCurveConfig, usdcDejaaaMarket.id, usdcDejaaaMarket.irmConfig);
        expect(irm.marketCurveConfig, usdcDejtrsyMarket.id, usdcDejtrsyMarket.irmConfig);
        expect(irm.owner, protocol.agent);

        skip(irm.borrowRateView.selector);
        skip(irm.rateAtTarget.selector);
    }

    // ---
    // WETH/wstETH
    // ---

    function test_wethWsteth_oracle() public checks("wethWsteth.oracle", "WstEthRateOracle", wethWstethMarket.oracle) {
        WstEthRateOracle o = WstEthRateOracle(wethWstethMarket.oracle);

        ossifiableProxy({admin: protocol.agent, implementation: wethWstethMarket.oracleImpl});

        expect(o.WSTETH, tokens.wstEth);

        skip(o.price.selector);
    }

    function test_wethWsteth_controller()
        public
        checks("wethWsteth.controller", "LidoLendMarketController", wethWstethMarket.controller)
    {
        _controller({
            market: wethWstethMarket,
            supplyCap: 10_000 ether,
            activation: CollateralActivationConfig({
                minActivationDelay: 10 minutes,
                maxActivationDelay: 2 hours,
                maxDelayInflow: 10_000 ether,
                minDepositAmount: 1 ether,
                activatingLockDuration: 0,
                minActivationAmount: 10 ether,
                maxGuardiansQuorumDelay: 36 hours,
                delayPerStrike: 2 hours,
                delayPerSuspect: 2 hours
            }),
            settlement: SettlementConfig({
                sliceFloorBps: 100, sliceFloorAssets: 10 ether, fullCutBelowCollateral: 10 ether, ltvStepBps: 100
            })
        });
    }

    function test_wethWsteth_vault() public checks("wethWsteth.vault", "LidoLendERC4626", wethWstethMarket.vault) {
        _vault({
            market: wethWstethMarket,
            asset: tokens.weth,
            name: "Lido wstETH/WETH Vault (hoodi)",
            symbol: "hoodiWSTETH-WETH"
        });
    }

    // ---
    // USDT/USDY
    // ---

    function test_usdtUsdy_oracle() public checks("usdtUsdy.oracle", "UsdyStableOracle", usdtUsdyMarket.oracle) {
        _usdyOracle({market: usdtUsdyMarket, stableUsdFeed: feeds.usdtUsd});
    }

    function test_usdtUsdy_controller()
        public
        checks("usdtUsdy.controller", "LidoLendMarketController", usdtUsdyMarket.controller)
    {
        _controller({
            market: usdtUsdyMarket,
            supplyCap: 25_000_000e6,
            activation: CollateralActivationConfig({
                minActivationDelay: 10 minutes,
                maxActivationDelay: 2 hours,
                maxDelayInflow: 25_000_000 ether,
                minDepositAmount: 2_500 ether,
                activatingLockDuration: 0,
                minActivationAmount: 25_000 ether,
                maxGuardiansQuorumDelay: 36 hours,
                delayPerStrike: 2 hours,
                delayPerSuspect: 2 hours
            }),
            settlement: SettlementConfig({
                sliceFloorBps: 100, sliceFloorAssets: 0, fullCutBelowCollateral: 25_000 ether, ltvStepBps: 100
            })
        });
    }

    function test_usdtUsdy_vault() public checks("usdtUsdy.vault", "LidoLendERC4626", usdtUsdyMarket.vault) {
        _vault({
            market: usdtUsdyMarket, asset: tokens.usdt, name: "Lido USDT/USDY Vault (hoodi)", symbol: "hoodiUSDT-USDY"
        });
    }

    // ---
    // USDC/USDY
    // ---

    function test_usdcUsdy_oracle() public checks("usdcUsdy.oracle", "UsdyStableOracle", usdcUsdyMarket.oracle) {
        _usdyOracle({market: usdcUsdyMarket, stableUsdFeed: feeds.usdcUsd});
    }

    function test_usdcUsdy_controller()
        public
        checks("usdcUsdy.controller", "LidoLendMarketController", usdcUsdyMarket.controller)
    {
        _controller({
            market: usdcUsdyMarket,
            supplyCap: 25_000_000e6,
            activation: CollateralActivationConfig({
                minActivationDelay: 10 minutes,
                maxActivationDelay: 2 hours,
                maxDelayInflow: 25_000_000 ether,
                minDepositAmount: 2_500 ether,
                activatingLockDuration: 0,
                minActivationAmount: 25_000 ether,
                maxGuardiansQuorumDelay: 36 hours,
                delayPerStrike: 2 hours,
                delayPerSuspect: 2 hours
            }),
            settlement: SettlementConfig({
                sliceFloorBps: 100, sliceFloorAssets: 0, fullCutBelowCollateral: 25_000 ether, ltvStepBps: 100
            })
        });
    }

    function test_usdcUsdy_vault() public checks("usdcUsdy.vault", "LidoLendERC4626", usdcUsdyMarket.vault) {
        _vault({
            market: usdcUsdyMarket, asset: tokens.usdc, name: "Lido USDC/USDY Vault (hoodi)", symbol: "hoodiUSDC-USDY"
        });
    }

    // ---
    // USDC/deJAAA
    // ---

    function test_usdcDejaaa_oracle()
        public
        checks("usdcDejaaa.oracle", "CentrifugeNavOracle", usdcDejaaaMarket.oracle)
    {
        _centrifugeNavOracle({
            market: usdcDejaaaMarket,
            vault: feeds.dejaaaVault,
            parameters: TrailingAnchorOracleBase.Parameters({
                maxPriceAboveAnchor: 0.0015 ether,
                maxPriceBelowAnchor: 0.0025 ether,
                maxAnchorContinuousRiseRate: 0.07 ether,
                maxAnchorContinuousFallRate: 0.01 ether,
                maxAnchorBelowBase: 0.0335 ether,
                maxAnchorAboveBase: 0.006 ether,
                reanchorDelay: 12 hours,
                reanchorWindow: 1 days
            }),
            operators: list(protocol.agent)
        });
    }

    function test_usdcDejaaa_controller()
        public
        checks("usdcDejaaa.controller", "LidoLendMarketController", usdcDejaaaMarket.controller)
    {
        _controller({
            market: usdcDejaaaMarket,
            supplyCap: 5_000_000e6,
            activation: CollateralActivationConfig({
                minActivationDelay: 10 minutes,
                maxActivationDelay: 2 hours,
                maxDelayInflow: 1_000_000 ether,
                minDepositAmount: 2_500 ether,
                activatingLockDuration: 0,
                minActivationAmount: 25_000 ether,
                maxGuardiansQuorumDelay: 36 hours,
                delayPerStrike: 2 hours,
                delayPerSuspect: 2 hours
            }),
            settlement: SettlementConfig({
                sliceFloorBps: 100, sliceFloorAssets: 20_000e6, fullCutBelowCollateral: 25_000 ether, ltvStepBps: 100
            })
        });
    }

    function test_usdcDejaaa_vault() public checks("usdcDejaaa.vault", "LidoLendERC4626", usdcDejaaaMarket.vault) {
        _vault({
            market: usdcDejaaaMarket, asset: tokens.usdc, name: "Lido Lend USDC (deJAAA)", symbol: "lendUSDCdeJAAA"
        });
    }

    // ---
    // USDC/deJTRSY
    // ---

    function test_usdcDejtrsy_oracle()
        public
        checks("usdcDejtrsy.oracle", "CentrifugeNavOracle", usdcDejtrsyMarket.oracle)
    {
        _centrifugeNavOracle({
            market: usdcDejtrsyMarket,
            vault: feeds.dejtrsyVault,
            parameters: TrailingAnchorOracleBase.Parameters({
                maxPriceAboveAnchor: 0.0005 ether,
                maxPriceBelowAnchor: 0.001 ether,
                maxAnchorContinuousRiseRate: 0.055 ether,
                maxAnchorContinuousFallRate: 0.005 ether,
                maxAnchorBelowBase: 0.019 ether,
                maxAnchorAboveBase: 0.0005 ether,
                reanchorDelay: 12 hours,
                reanchorWindow: 1 days
            }),
            operators: list(protocol.agent)
        });
    }

    function test_usdcDejtrsy_controller()
        public
        checks("usdcDejtrsy.controller", "LidoLendMarketController", usdcDejtrsyMarket.controller)
    {
        _controller({
            market: usdcDejtrsyMarket,
            supplyCap: 5_000_000e6,
            activation: CollateralActivationConfig({
                minActivationDelay: 10 minutes,
                maxActivationDelay: 2 hours,
                maxDelayInflow: 1_000_000 ether,
                minDepositAmount: 2_500 ether,
                activatingLockDuration: 0,
                minActivationAmount: 25_000 ether,
                maxGuardiansQuorumDelay: 36 hours,
                delayPerStrike: 2 hours,
                delayPerSuspect: 2 hours
            }),
            settlement: SettlementConfig({
                sliceFloorBps: 100, sliceFloorAssets: 20_000e6, fullCutBelowCollateral: 25_000 ether, ltvStepBps: 100
            })
        });
    }

    function test_usdcDejtrsy_vault() public checks("usdcDejtrsy.vault", "LidoLendERC4626", usdcDejtrsyMarket.vault) {
        _vault({
            market: usdcDejtrsyMarket, asset: tokens.usdc, name: "Lido Lend USDC (deJTRSY)", symbol: "lendUSDCdeJTRSY"
        });
    }

    // ---
    // SHARED MARKET CHECKS
    // ---

    /// @notice A market's controller: its own values, and the roles and skips every Hoodi market shares.
    function _controller(
        Market memory market,
        uint256 supplyCap,
        CollateralActivationConfig memory activation,
        SettlementConfig memory settlement
    ) internal {
        LidoLendMarketController c = LidoLendMarketController(market.controller);

        ossifiableProxy({admin: protocol.agent, implementation: implementations.marketController});

        expect(c.LIDO_LEND, protocol.core);
        expect(c.collateralActivationConfig, activation);
        expect(c.guardianSignals, market.guardianSignals);
        expect(c.hasBadDebt, false);
        expect(c.isFrozen, false);
        expect(c.isPaused, false);
        expect(c.marketId, market.id);
        expect(c.settlementConfig, settlement);
        expect(c.supplyCap, supplyCap);

        roles(c.DEFAULT_ADMIN_ROLE, protocol.agent);
        roles(c.FREEZER_ROLE, protocol.dashboard);
        roles(c.MANAGER_ROLE, protocol.ownerFacade, protocol.dashboard);
        roles(c.PAUSER_ROLE, protocol.circuitBreaker, protocol.resealManager);
        roles(c.RESUMER_ROLE, protocol.resealManager);
        roles(c.UNFREEZER_ROLE, protocol.ownerFacade);

        skip(c.MAX_BORROW_SHARE_RATE.selector);
        skip(c.PAUSE_INFINITELY.selector);
        skip(c.currentActivationDelay.selector);
        skip(c.currentInflow.selector);
        skip(c.getResumeSinceTimestamp.selector);
        skip(c.hasInstantActivation.selector);
        skip(c.maxDeposit.selector);
        skip(c.maxWithdrawableAssets.selector);
        skip(c.nextSettlementBorrower.selector);
        skip(c.positionOf.selector);
        skip(c.settlementBorrowers.selector);
        skip(c.settlementBorrowersCount.selector);
        skip(c.settlementFor.selector);
        skip(c.settlementLtv.selector);
        skip(c.supportsInterface.selector);
    }

    /// @notice A market's vault: its asset, name and symbol, and the skips every Hoodi vault shares.
    function _vault(Market memory market, address asset, string memory name, string memory symbol) internal {
        LidoLendERC4626 v = LidoLendERC4626(market.vault);

        ossifiableProxy({admin: protocol.agent, implementation: implementations.vault});

        expect(v.LIDO_LEND, protocol.core);
        expect(v.asset, asset);
        expect(v.controller, market.controller);
        expect(v.decimals, 18);
        expect(v.marketId, market.id);
        expect(v.name, name);
        expect(v.symbol, symbol);

        skip(v.DEFAULT_MAX_SETTLEMENT_ITERATIONS.selector);
        skip(v.allowance.selector);
        skip(v.balanceOf.selector);
        skip(v.convertToAssets.selector);
        skip(v.convertToShares.selector);
        skip(v.managedSupplyShares.selector);
        skip(v.marketParams.selector);
        skip(v.maxDeposit.selector);
        skip(v.maxMint.selector);
        skip(v.maxRedeem.selector);
        skip(v.maxWithdraw.selector);
        skip(v.previewDeposit.selector);
        skip(v.previewMint.selector);
        skip(v.previewRedeem.selector);
        skip(v.previewWithdraw.selector);
        skip(v.totalAssets.selector);
        skip(v.totalSupply.selector);
    }

    /// @notice A USDY market's oracle: its price bounds, the USDY source and its stablecoin's USD feed.
    function _usdyOracle(Market memory market, address stableUsdFeed) internal {
        UsdyStableOracle o = UsdyStableOracle(market.oracle);

        ossifiableProxy({admin: protocol.agent, implementation: market.oracleImpl});

        expect(o.MAX_PRICE, 100e24);
        expect(o.MIN_PRICE, 0.1e24);
        expect(o.USDY_ORACLE, feeds.usdy);
        expect(o.stableUsdFeed, stableUsdFeed);

        skip(o.price.selector);
        skip(o.scale.selector);
    }

    /// @notice A trailing anchor oracle over a Centrifuge vault: its vault, parameters and roles, with `operators`
    ///         holding `MANAGER_ROLE` and `PRICE_ACCEPTOR_ROLE`, and pricing not suspended. The anchor and the price
    ///         move with the vault's price, so they are checked against each other: the anchor between the floor and
    ///         the ceiling of `basePrice`, the price within the bounds around the anchor, and a pending anchor outside
    ///         them.
    function _centrifugeNavOracle(
        Market memory market,
        address vault,
        TrailingAnchorOracleBase.Parameters memory parameters,
        address[] memory operators
    ) internal {
        CentrifugeNavOracle o = CentrifugeNavOracle(market.oracle);

        ossifiableProxy({admin: protocol.agent, implementation: market.oracleImpl});

        expect(o.VAULT, vault);
        expect(o.MAX_PRICE_AGE, 7 days);
        expect(o.PRICE_SCALE, 1e6);
        expect(o.MAX_PRICING_SUSPENSION, 7 days);
        expect(o.MIN_REANCHOR_DELAY, 1 hours);
        expect(o.MIN_REANCHOR_WINDOW, 1 hours);
        expect(o.maxPriceAboveAnchor, parameters.maxPriceAboveAnchor);
        expect(o.maxPriceBelowAnchor, parameters.maxPriceBelowAnchor);
        expect(o.maxAnchorContinuousRiseRate, parameters.maxAnchorContinuousRiseRate);
        expect(o.maxAnchorContinuousFallRate, parameters.maxAnchorContinuousFallRate);
        expect(o.maxAnchorBelowBase, parameters.maxAnchorBelowBase);
        expect(o.maxAnchorAboveBase, parameters.maxAnchorAboveBase);
        expect(o.reanchorDelay, parameters.reanchorDelay);
        expect(o.reanchorWindow, parameters.reanchorWindow);
        expect(o.pricingResumesAt, 0);

        roles(o.DEFAULT_ADMIN_ROLE, protocol.agent);
        roles(o.MANAGER_ROLE, operators);
        roles(o.PRICE_ACCEPTOR_ROLE, operators);

        _accessControlEnumerable(o.supportsInterface);

        uint256 base = o.basePrice();
        uint256 anchor = o.anchorPrice();
        uint256 lowerBound = Math.mulDiv(anchor, 1e18 - parameters.maxPriceBelowAnchor, 1e18);
        uint256 upperBound = Math.mulDiv(anchor, 1e18 + parameters.maxPriceAboveAnchor, 1e18);
        expect(o.basePrice, Range(1, type(uint256).max, false));
        expect(
            o.anchorPrice,
            Range(
                base - Math.mulDiv(base, parameters.maxAnchorBelowBase, 1e18),
                base + Math.mulDiv(base, parameters.maxAnchorAboveBase, 1e18),
                false
            )
        );
        expect(o.anchorAt, Range(1, block.timestamp, false));
        expect(o.price, Range(lowerBound * o.PRICE_SCALE(), upperBound * o.PRICE_SCALE(), false));
        expect(o.pendingAnchorAt, Range(0, block.timestamp, false));
        if (o.pendingAnchorAt() == 0) {
            expect(o.pendingAnchorPrice, exactly(0));
        } else if (o.pendingAnchorPrice() > anchor) {
            expect(o.pendingAnchorPrice, Range(upperBound + 1, type(uint256).max, false));
        } else {
            expect(o.pendingAnchorPrice, Range(1, lowerBound - 1, false));
        }
    }
}
