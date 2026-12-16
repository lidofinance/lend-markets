// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {CentrifugeNavOracle, ICentrifugeVault} from "../../../../src/oracle/CentrifugeNavOracle.sol";
import {ForkStack} from "../../helpers/ForkStack.sol";

/// @notice A market on `CentrifugeNavOracle`, the trailing anchor oracle over a Centrifuge share class's vault, on
///         every such market.
contract CentrifugeNavOracleForkTest is ForkStack {
    CentrifugeNavOracle internal oracle;
    ICentrifugeVault internal vault;

    function setUp() public {
        _setUpTarget();
        try CentrifugeNavOracle(address(market.oracle)).VAULT() returns (ICentrifugeVault v) {
            vault = v;
        } catch {
            vm.skip(true, "CentrifugeNavOracle: the market's oracle is another kind");
        }
        oracle = CentrifugeNavOracle(address(market.oracle));
        vm.clearMockedCalls(); // the vault's own price and stamp
    }

    /// @dev The price is the vault's value of `10^36 / PRICE_SCALE` share units, the 18-decimal share price, at the
    ///      oracle's scale.
    function test_price_isTheVaultsPrice() public view {
        uint256 vaultPrice = vault.convertToAssets(1e36 / oracle.PRICE_SCALE());
        assertEq(oracle.price(), vaultPrice * oracle.PRICE_SCALE());
    }

    /// @dev The vault's own stamp drives the age check: the price is returned up to `MAX_PRICE_AGE` after the stamp
    ///      and refused one second later with `StalePrice(computedAt)`. The vault's live value and stamp are held
    ///      across the warp, since a Hoodi mock vault derives both from the block time.
    function test_price_refusedOlderThanMaxPriceAge() public {
        uint64 computedAt = vault.priceLastUpdated();
        uint256 maxAge = oracle.MAX_PRICE_AGE();
        assertLe(block.timestamp - computedAt, maxAge, "live price within the age limit");
        bytes memory valueCall = abi.encodeCall(ICentrifugeVault.convertToAssets, (1e36 / oracle.PRICE_SCALE()));
        vm.mockCall(address(vault), valueCall, abi.encode(vault.convertToAssets(1e36 / oracle.PRICE_SCALE())));
        vm.mockCall(address(vault), abi.encodeCall(ICentrifugeVault.priceLastUpdated, ()), abi.encode(computedAt));

        vm.warp(computedAt + maxAge);
        assertGt(oracle.price(), 0, "priced on the last second of the age limit");
        vm.warp(computedAt + maxAge + 1);
        vm.expectRevert(abi.encodeWithSelector(CentrifugeNavOracle.StalePrice.selector, uint256(computedAt)));
        oracle.price();
    }
}
