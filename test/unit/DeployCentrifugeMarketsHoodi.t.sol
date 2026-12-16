// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {Test} from "forge-std/Test.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";

import {IOracle} from "@lido-lend/src/interfaces/IOracle.sol";
import {CentrifugeMocks, CentrifugeVaultMock} from "../../script/deploy/hoodi/CentrifugeMocks.sol";
import {DeployUsdcDejaaaHoodi} from "../../script/deploy/hoodi/markets/DeployUsdcDejaaaHoodi.s.sol";
import {DeployUsdcDejtrsyHoodi} from "../../script/deploy/hoodi/markets/DeployUsdcDejtrsyHoodi.s.sol";

import {MockERC20} from "../setup/Mocks.sol";

/// @dev The USDC/deJAAA script's oracle, deployed from this contract for an Agent.
contract HoodiDejaaaOracle is DeployUsdcDejaaaHoodi {
    constructor(address agent) {
        protocol.agent = agent;
        deployer = address(this);
    }

    function deployOracle() external returns (address) {
        return getOrDeployPriceOracle();
    }
}

/// @dev The USDC/deJTRSY script's oracle, deployed from this contract for an Agent.
contract HoodiDejtrsyOracle is DeployUsdcDejtrsyHoodi {
    constructor(address agent) {
        protocol.agent = agent;
        deployer = address(this);
    }

    function deployOracle() external returns (address) {
        return getOrDeployPriceOracle();
    }
}

/// @notice The oracles of the Hoodi Centrifuge market scripts deploy at any time after the mocks', whose prices grow
///         from their start, and price at their vault's share value. The expected prices are recomputed here from
///         the mocks' reads.
contract DeployCentrifugeMarketsHoodiTest is Test {
    /// @dev Monday 2026-11-23 05:00 UTC, as in the mocks' own test.
    uint256 internal constant DEPLOYED_AT = 1_795_392_000 + 5 hours;

    function setUp() public {
        vm.warp(DEPLOYED_AT);
        vm.etch(CentrifugeMocks.HUSDC, address(new MockERC20("hUSDC", "hUSDC", 6)).code);
        CentrifugeMocks.deployMissing();
    }

    function testFuzz_oracles_deployAndPriceAtTheSourceAfterAnyGrowth(uint256 elapsed) public {
        vm.warp(DEPLOYED_AT + bound(elapsed, 0, 3 * 365 days));
        address agent = makeAddr("agent");

        address dejaaaOracle = new HoodiDejaaaOracle(agent).deployOracle();
        address dejtrsyOracle = new HoodiDejtrsyOracle(agent).deployOracle();

        _assertPrice(dejaaaOracle, CentrifugeMocks.dejaaaVault(), CentrifugeMocks.dejaaa(), "deJAAA");
        _assertPrice(dejtrsyOracle, CentrifugeMocks.dejtrsyVault(), CentrifugeMocks.dejtrsy(), "deJTRSY");
    }

    /// @dev The oracle prices one whole collateral token at the vault's value of it in the loan token's raw units,
    ///      at 36 decimals over the collateral's raw unit.
    function _assertPrice(address oracle, address vault, address collateral, string memory name) private view {
        uint256 decimals = IERC20Metadata(collateral).decimals();
        uint256 expected = CentrifugeVaultMock(vault).convertToAssets(10 ** decimals) * 10 ** (36 - decimals);
        assertApproxEqRel(IOracle(oracle).price(), expected, 1e13, name);
    }
}
