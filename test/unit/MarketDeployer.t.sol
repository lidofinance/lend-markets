// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {Test} from "forge-std/Test.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {MarketParams} from "@lido-lend/src/interfaces/IMorpho.sol";
import {MarketParamsLib} from "@lido-lend/src/libraries/MarketParamsLib.sol";

import {OssifiableProxy} from "../../src/proxy/OssifiableProxy.sol";
import {CoreConfig, ProtocolAddresses, ProtocolDeployer} from "../../script/lib/ProtocolDeployer.sol";
import {
    ActivationCall,
    ActivationMotionConfig,
    IMarketActivation,
    MarketDeployConfig,
    MarketDeployer,
    MarketDeploymentResult
} from "../../script/lib/MarketDeployer.sol";
import {MockERC20, MockPriceOracle} from "../setup/Mocks.sol";

/// @dev The CircuitBreaker's admin view, all that the backbone and the market checks read.
contract CircuitBreakerAdminStub {
    address public immutable ADMIN;

    constructor(address admin) {
        ADMIN = admin;
    }
}

/// @dev A contract that answers the proxy views as the Agent's proxy but has other code.
contract ProxyViewStub {
    address public proxy__getAdmin;
    address public proxy__getImplementation;

    constructor(address admin, address implementation) {
        proxy__getAdmin = admin;
        proxy__getImplementation = implementation;
    }
}

contract MarketDeployerHarness is ProtocolDeployer {
    function deployBackbone(address agent, address executor, address resealManager)
        external
        returns (ProtocolAddresses memory)
    {
        CoreConfig memory c;
        c.admin = agent;
        c.manager = executor;
        c.resealManager = resealManager;
        return _deployBackbone(c, address(new CircuitBreakerAdminStub(executor)), address(this));
    }

    function deployMarket(ProtocolAddresses memory p, MarketDeployConfig memory c)
        external
        returns (MarketDeploymentResult memory)
    {
        return MarketDeployer.deployMarket(p, c);
    }

    function checkPriceFeedProxy(address priceFeed, address admin, bytes32 implementationCodeHash) external view {
        MarketDeployer.checkPriceFeedProxy(priceFeed, admin, implementationCodeHash);
    }

    function activationCalls(
        ProtocolAddresses memory p,
        MarketDeploymentResult memory d,
        ActivationMotionConfig memory a
    ) external pure returns (ActivationCall[] memory) {
        return MarketDeployer.activationCalls(p, d, a);
    }

    function activationScript(
        ProtocolAddresses memory p,
        MarketDeploymentResult memory d,
        ActivationMotionConfig memory a
    ) external pure returns (bytes memory) {
        return MarketDeployer.evmScript(MarketDeployer.activationCalls(p, d, a));
    }
}

contract MarketDeployerTest is Test {
    using MarketParamsLib for MarketParams;

    MarketDeployerHarness internal harness;
    ProtocolAddresses internal protocol;
    address internal agent = makeAddr("agent");
    address internal executor = makeAddr("executor");
    MockERC20 internal loan;
    MockERC20 internal collateral;

    function setUp() external {
        harness = new MarketDeployerHarness();
        protocol = harness.deployBackbone(agent, executor, makeAddr("resealManager"));
        loan = new MockERC20("Loan", "LOAN", 18);
        collateral = new MockERC20("Collateral", "COLL", 18);
    }

    function test_deployMarket_deploysTheComponentsOverTheProtocol() external {
        MarketDeployConfig memory c = _config(_oracle(agent, 1e36));

        MarketDeploymentResult memory d = harness.deployMarket(protocol, c);

        assertEq(d.deployedBlock, 0, "deployedBlock");
        assertEq(d.params.loanToken, address(loan), "loan");
        assertEq(d.params.collateralToken, address(collateral), "collateral");
        assertEq(d.params.oracle, c.market.oracle, "oracle");
        assertEq(d.params.irm, protocol.irmRouter, "irm");
        assertEq(d.params.lltv, c.market.lltv, "lltv");
        assertEq(abi.encode(d.id), abi.encode(d.params.id()), "id");
        assertGt(d.controller.code.length, 0, "controller");
        assertGt(d.guardianSignals.code.length, 0, "guardianSignals");
        assertGt(d.irmConfig.code.length, 0, "irmConfig");
        assertEq(IERC4626(d.vault).asset(), address(loan), "vault asset");
        assertEq(OssifiableProxy(payable(d.vault)).proxy__getAdmin(), agent, "vault proxy admin");
    }

    function testRevert_deployMarket_wrongChain() external {
        MarketDeployConfig memory c = _config(_oracle(agent, 1e36));
        vm.chainId(protocol.chainId + 1);
        vm.expectRevert(
            abi.encodeWithSelector(MarketDeployer.WrongChain.selector, protocol.chainId, protocol.chainId + 1)
        );
        harness.deployMarket(protocol, c);
    }

    function testRevert_deployMarket_protocolOfAnotherAgent() external {
        MarketDeployConfig memory c = _config(_oracle(agent, 1e36));
        address other = makeAddr("other");
        protocol.agent = other;
        vm.expectRevert(
            abi.encodeWithSelector(MarketDeployer.IncompatibleDependency.selector, bytes32("agent"), other, agent)
        );
        harness.deployMarket(protocol, c);
    }

    function testRevert_deployMarket_tokenWithoutCode() external {
        MarketDeployConfig memory c = _config(_oracle(agent, 1e36));
        address token = makeAddr("token");
        c.market.collateralToken = token;
        vm.expectRevert(abi.encodeWithSelector(MarketDeployer.MissingCode.selector, token));
        harness.deployMarket(protocol, c);
    }

    function testRevert_deployMarket_noCommittee() external {
        MarketDeployConfig memory c = _config(_oracle(agent, 1e36));
        c.committee.quorum = 0;
        vm.expectRevert(MarketDeployer.MissingCommittee.selector);
        harness.deployMarket(protocol, c);
    }

    function testRevert_deployMarket_oracleOfAnotherAdmin() external {
        address other = makeAddr("other");
        MarketDeployConfig memory c = _config(_oracle(other, 1e36));
        vm.expectRevert(
            abi.encodeWithSelector(
                MarketDeployer.IncompatibleDependency.selector, bytes32("priceFeed.admin"), agent, other
            )
        );
        harness.deployMarket(protocol, c);
    }

    function testRevert_deployMarket_zeroPrice() external {
        MarketDeployConfig memory c = _config(_oracle(agent, 0));
        vm.expectRevert("Price feed is zero");
        harness.deployMarket(protocol, c);
    }

    function testRevert_checkPriceFeedProxy_notAnOssifiableProxy() external {
        address implementation = address(new MockPriceOracle());
        address stub = address(new ProxyViewStub(agent, implementation));
        vm.expectRevert(abi.encodeWithSelector(MarketDeployer.PriceFeedCodeMismatch.selector, stub));
        harness.checkPriceFeedProxy(stub, agent, implementation.codehash);
    }

    function testRevert_checkPriceFeedProxy_otherImplementation() external {
        address oracle = _oracle(agent, 1e36);
        address implementation = OssifiableProxy(payable(oracle)).proxy__getImplementation();
        vm.expectRevert(abi.encodeWithSelector(MarketDeployer.PriceFeedCodeMismatch.selector, implementation));
        harness.checkPriceFeedProxy(oracle, agent, keccak256("other"));
    }

    function testRevert_activationCalls_missingActor() external {
        MarketDeploymentResult memory d = harness.deployMarket(protocol, _config(_oracle(agent, 1e36)));
        ActivationMotionConfig memory a = _activation(0.1e18);
        a.pauser = address(0);
        vm.expectRevert(MarketDeployer.MissingActivationActor.selector);
        harness.activationCalls(protocol, d, a);
        a = _activation(0.1e18);
        a.steward = address(0);
        vm.expectRevert(MarketDeployer.MissingActivationActor.selector);
        harness.activationCalls(protocol, d, a);
    }

    /// @dev The EVMScript is the spec id `0x00000001`, then per call its 20-byte target, its calldata length as 4 bytes
    ///      and its calldata: the IRM config, the route, the creation, a non-zero fee, the steward and the pauser.
    function testFuzz_activationScript_isTheSpecEncodingOfTheCalls(uint256 fee, bool enableSettlement) external {
        fee = bound(fee, 0, 0.25e18);
        MarketDeploymentResult memory d = harness.deployMarket(protocol, _config(_oracle(agent, 1e36)));
        ActivationMotionConfig memory a = _activation(fee);
        a.enableSettlement = enableSettlement;

        bytes memory expected = abi.encodePacked(
            bytes4(0x00000001),
            _encoded(
                protocol.adaptiveCurveIrm, abi.encodeCall(IMarketActivation.applyIrmConfig, (d.params, d.irmConfig))
            ),
            _encoded(
                protocol.irmRouter,
                abi.encodeCall(IMarketActivation.setMarketIrm, (d.params, protocol.adaptiveCurveIrm))
            ),
            _encoded(
                protocol.ownerFacade,
                abi.encodeCall(IMarketActivation.createMarket, (d.params, d.controller, enableSettlement))
            )
        );
        if (fee != 0) {
            expected = abi.encodePacked(
                expected, _encoded(protocol.ownerFacade, abi.encodeCall(IMarketActivation.setFee, (d.params, fee)))
            );
        }
        expected = abi.encodePacked(
            expected,
            _encoded(protocol.dashboard, abi.encodeCall(IMarketActivation.addMarketSteward, (d.id, a.steward))),
            _encoded(
                protocol.circuitBreaker, abi.encodeCall(IMarketActivation.registerPauser, (d.controller, a.pauser))
            )
        );

        assertEq(harness.activationScript(protocol, d, a), expected);
        assertEq(harness.activationCalls(protocol, d, a).length, fee == 0 ? 5 : 6, "calls");
    }

    function _encoded(address target, bytes memory data) private pure returns (bytes memory) {
        return abi.encodePacked(bytes20(target), bytes4(uint32(data.length)), data);
    }

    function _oracle(address admin, uint256 price) private returns (address) {
        return address(
            new OssifiableProxy(
                address(new MockPriceOracle()), admin, abi.encodeCall(MockPriceOracle.initialize, (price))
            )
        );
    }

    function _activation(uint256 fee) private returns (ActivationMotionConfig memory a) {
        a.pauser = makeAddr("pauser");
        a.steward = makeAddr("steward");
        a.enableSettlement = true;
        a.fee = fee;
    }

    function _config(address oracle) private returns (MarketDeployConfig memory c) {
        c.guardianGroup = keccak256("loan-collateral");
        c.market.loanToken = address(loan);
        c.market.collateralToken = address(collateral);
        c.market.oracle = oracle;
        c.market.lltv = 0.98e18;
        c.market.supplyCap = 5_000 ether;
        c.market.activationConfig.minActivationDelay = 2 hours;
        c.market.activationConfig.maxActivationDelay = 8 hours;
        c.market.activationConfig.maxDelayInflow = 1_000 ether;
        c.market.activationConfig.minDepositAmount = 1 ether;
        c.market.activationConfig.minActivationAmount = 10 ether;
        c.market.activationConfig.maxGuardiansQuorumDelay = 48 hours;
        c.market.activationConfig.delayPerStrike = 12 hours;
        c.market.activationConfig.delayPerSuspect = 12 hours;
        c.market.settlementConfig.sliceFloorBps = 100;
        c.market.settlementConfig.sliceFloorAssets = 10 ether;
        c.market.settlementConfig.fullCutBelowCollateral = 10 ether;
        c.market.settlementConfig.ltvStepBps = 100;
        c.wrapper.name = "Lido Lend LOAN (COLL)";
        c.wrapper.symbol = "lendLOANCOLL";
        c.committee.guardians = new address[](1);
        c.committee.guardians[0] = makeAddr("guardian");
        c.committee.quorum = 1;
        c.committee.suspectWindow = 1 days;
        c.curve.curveSteepness = 4e18;
        c.curve.adjustmentSpeed = 50 ether / int256(365 days);
        c.curve.targetUtilization = 0.9e18;
        c.curve.initialRateAtTarget = 0.02 ether / int256(365 days);
        c.curve.minRateAtTarget = 0.001 ether / int256(365 days);
        c.curve.maxRateAtTarget = 0.04 ether / int256(365 days);
        c.curve.maxBorrowRate = 0.04 ether / uint256(365 days);
    }
}
