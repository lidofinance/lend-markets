// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {Market as MorphoMarket} from "@lido-lend/src/interfaces/IMorpho.sol";
import {MathLib} from "@lido-lend/src/libraries/MathLib.sol";
import {SharesMathLib} from "@lido-lend/src/libraries/SharesMathLib.sol";

import {Market} from "../setup/Types.sol";
import {MarketActions} from "../setup/MarketActions.sol";
import {ForkStack} from "./helpers/ForkStack.sol";

/// @notice The market's fee on the live core, at the fee the market carries: an accrual mints the fee's share of the
///         interest to the core's fee recipient as supply shares, priced at the totals after the interest net of the
///         fee, and the recipient redeems them for the fee. Runs on every market.
contract FeeAccrualForkTest is ForkStack {
    using MarketActions for Market;
    using MathLib for uint256;
    using SharesMathLib for uint256;

    function setUp() public {
        _setUpTarget();
        _seedLenderAndBorrower();
    }

    function testFuzz_accrual_mintsTheFeeToTheRecipient(uint256 dt) public {
        dt = bound(dt, 1, 365 days);
        address recipient = market.core.feeRecipient();
        MorphoMarket memory before = market.core.market(market.id);
        uint256 recipientShares = market.core.position(market.id, recipient).supplyShares;
        vm.warp(block.timestamp + dt);
        (uint256 interest, uint256 feeShares) = _expectedAccrual(before);

        market.accrueInterest();

        MorphoMarket memory accrued = market.core.market(market.id);
        assertEq(accrued.totalBorrowAssets, before.totalBorrowAssets + interest, "the debt grows by the interest");
        assertEq(accrued.totalSupplyAssets, before.totalSupplyAssets + interest, "the supply grows by the interest");
        assertEq(accrued.totalSupplyShares, before.totalSupplyShares + feeShares, "the fee shares are the new shares");
        assertEq(
            market.core.position(market.id, recipient).supplyShares,
            recipientShares + feeShares,
            "the recipient holds the fee shares"
        );
    }

    function test_accrual_feeRecipientRedeemsTheFee() public {
        uint256 fee = market.core.market(market.id).fee;
        if (fee == 0) vm.skip(true, "FeeAccrual: the market charges no fee");
        address recipient = market.core.feeRecipient();
        assertTrue(recipient != address(0), "a market that charges a fee has a recipient");
        uint256 recipientShares = market.core.position(market.id, recipient).supplyShares;
        vm.warp(block.timestamp + 30 days);
        uint256 feeAmount = market.pendingInterest().wMulDown(fee);
        market.accrueInterest();
        uint256 feeShares = market.core.position(market.id, recipient).supplyShares - recipientShares;
        assertGt(feeShares, 0, "a month of interest earns fee shares");

        uint256 assets = market.coreWithdraw(recipient, feeShares);

        // The shares round down from the fee and the assets down from the shares, each by less than a unit.
        assertApproxEqAbs(assets, feeAmount, 1, "the recipient redeems the fee");
        assertLe(assets, feeAmount, "the redemption pays no more than the fee");
    }

    /// @dev Morpho's accrual over the totals `m` at this block: the interest at the IRM's rate, and the fee shares that
    ///      the fee's share of it buys at the totals after the interest net of the fee.
    function _expectedAccrual(MorphoMarket memory m) private view returns (uint256 interest, uint256 feeShares) {
        interest = market.pendingInterest();
        uint256 feeAmount = interest.wMulDown(m.fee);
        feeShares = feeAmount.toSharesDown(uint256(m.totalSupplyAssets) + interest - feeAmount, m.totalSupplyShares);
    }
}
