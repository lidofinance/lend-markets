// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {Test} from "forge-std/Test.sol";
import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";

import {CentrifugeNavOracle} from "../../src/oracle/CentrifugeNavOracle.sol";
import {ChainlinkOracle} from "../../src/oracle/ChainlinkOracle.sol";
import {TrailingAnchorOracleBase} from "../../src/oracle/TrailingAnchorOracleBase.sol";
import {OssifiableProxy} from "../../src/proxy/OssifiableProxy.sol";
import {
    CentrifugeMocks,
    CentrifugeVaultMock,
    ChainlinkFeedMock,
    MemberListMock,
    ShareTokenMock
} from "../../script/deploy/hoodi/CentrifugeMocks.sol";

import {IOssifiableProxy} from "../setup/IOssifiableProxy.sol";
import {MockERC20} from "../setup/Mocks.sol";
import {TrailingAnchorOracleModel} from "../setup/TrailingAnchorOracleModel.sol";

/// @notice The Hoodi Centrifuge mocks: a member list, four share tokens, a vault per token and a feed per vault, each
///         behind an `OssifiableProxy` that the Hoodi multisig administers. Each vault repeats the mainnet price
///         calendar from the block time: one valuation per business day at 12:00 UTC, accrued to the next business
///         day, posted on a later day between 09:00 and 20:00 UTC, with ±50 ppm of noise. Each feed reports
///         its vault's price at its decimals, written at the post and every 27 hours after it. The owner moves a vault
///         with four knobs. The expected prices and times are recomputed here from that calendar, valuation by
///         valuation.
contract CentrifugeMocksHoodiTest is Test {
    uint256 internal constant WAD = 1e18;
    uint256 internal constant YEAR = 365 days;
    uint256 internal constant HEARTBEAT = 27 hours;
    /// @dev Monday 2026-11-23 00:00 UTC.
    uint256 internal constant MONDAY = 1_795_392_000;
    /// @dev The mocks are deployed on that Monday at 05:00, before its valuation.
    uint256 internal constant DEPLOYED_AT = MONDAY + 5 hours;
    /// @dev The Hoodi scripts' age limits: the vault's for deJTRSY and deJAAA, the feed's for JTRSY and JAAA.
    uint256 internal constant VAULT_MAX_PRICE_AGE = 7 days;
    uint256 internal constant FEED_MAX_PRICE_AGE = 2 days;
    address internal constant OWNER = CentrifugeMocks.OWNER;
    address internal constant HUSDC = CentrifugeMocks.HUSDC;
    /// @dev Class indices: JTRSY, JAAA, deJTRSY, deJAAA.
    uint256 internal constant JTRSY = 0;
    uint256 internal constant JAAA = 1;
    uint256 internal constant DEJTRSY = 2;
    uint256 internal constant DEJAAA = 3;

    MemberListMock internal memberList;
    ShareTokenMock internal jtrsy;
    ShareTokenMock internal jaaa;
    ShareTokenMock internal dejtrsy;
    ShareTokenMock internal dejaaa;
    CentrifugeVaultMock[4] internal vaults;
    ChainlinkFeedMock[4] internal feeds;

    /// @dev A class: its token and decimals, its feed's decimals, and the checkpoint and rate the expected prices
    ///      start from.
    struct Expected {
        address share;
        uint8 shareDecimals;
        uint8 feedDecimals;
        uint256 basePrice;
        uint256 baseTime;
        int256 ratePerYear;
    }

    function setUp() public {
        vm.warp(DEPLOYED_AT);
        // hUSDC lives on Hoodi; each vault reads its decimals, which the mock keeps in its code, when initialized.
        vm.etch(HUSDC, address(new MockERC20("hUSDC", "hUSDC", 6)).code);
        CentrifugeMocks.deployMissing();
        memberList = MemberListMock(CentrifugeMocks.memberList());
        jtrsy = ShareTokenMock(CentrifugeMocks.jtrsy());
        jaaa = ShareTokenMock(CentrifugeMocks.jaaa());
        dejtrsy = ShareTokenMock(CentrifugeMocks.dejtrsy());
        dejaaa = ShareTokenMock(CentrifugeMocks.dejaaa());
        vaults[JTRSY] = CentrifugeVaultMock(CentrifugeMocks.jtrsyVault());
        vaults[JAAA] = CentrifugeVaultMock(CentrifugeMocks.jaaaVault());
        vaults[DEJTRSY] = CentrifugeVaultMock(CentrifugeMocks.dejtrsyVault());
        vaults[DEJAAA] = CentrifugeVaultMock(CentrifugeMocks.dejaaaVault());
        feeds[JTRSY] = ChainlinkFeedMock(CentrifugeMocks.jtrsyFeed());
        feeds[JAAA] = ChainlinkFeedMock(CentrifugeMocks.jaaaFeed());
        feeds[DEJTRSY] = ChainlinkFeedMock(CentrifugeMocks.dejtrsyFeed());
        feeds[DEJAAA] = ChainlinkFeedMock(CentrifugeMocks.dejaaaFeed());
    }

    // ---
    // PROXIES AND DEPLOYMENT
    // ---

    /// @dev Each mock is a proxy at its library address, administered by the multisig, over a deployed implementation.
    function test_mocks_areProxiesTheOwnerAdministers() public view {
        address[13] memory proxies = _proxies();
        for (uint256 i; i < proxies.length; ++i) {
            assertGt(proxies[i].code.length, 0, "deployed");
            assertEq(IOssifiableProxy(proxies[i]).proxy__getAdmin(), OWNER, "the multisig administers it");
            address implementation = IOssifiableProxy(proxies[i]).proxy__getImplementation();
            assertGt(implementation.code.length, 0, "the implementation is deployed");
        }
    }

    /// @dev The implementations are the library's and refuse `initialize`; the four tokens share one code, as do the
    ///      four vaults and the four feeds.
    function testRevert_initialize_bareImplementations() public {
        MemberListMock memberListImplementation = MemberListMock(_implementation(address(memberList)));
        ShareTokenMock tokenImplementation = ShareTokenMock(_implementation(address(jtrsy)));
        CentrifugeVaultMock vaultImplementation = CentrifugeVaultMock(_implementation(address(vaults[JTRSY])));
        ChainlinkFeedMock feedImplementation = ChainlinkFeedMock(_implementation(address(feeds[JTRSY])));
        assertEq(address(memberListImplementation), CentrifugeMocks.memberListImplementation(), "member list");
        assertEq(address(tokenImplementation), CentrifugeMocks.shareTokenImplementation(), "share token");
        assertEq(address(vaultImplementation), CentrifugeMocks.vaultImplementation(), "vault");
        assertEq(address(feedImplementation), CentrifugeMocks.feedImplementation(), "feed");
        assertEq(_implementation(address(dejaaa)), CentrifugeMocks.shareTokenImplementation(), "one token code");
        assertEq(_implementation(address(vaults[DEJAAA])), CentrifugeMocks.vaultImplementation(), "one vault code");
        assertEq(_implementation(address(feeds[DEJAAA])), CentrifugeMocks.feedImplementation(), "one feed code");

        vm.expectRevert(Initializable.InvalidInitialization.selector);
        memberListImplementation.initialize(address(this));
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        tokenImplementation.initialize("X", "X", 6, address(this), MemberListMock(address(0)));
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        vaultImplementation.initialize(address(this), address(jtrsy), HUSDC, 1e18, 0);
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        feedImplementation.initialize(vaults[JTRSY], 18);
    }

    function testRevert_initialize_secondTimeOnTheProxies() public {
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        memberList.initialize(address(this));
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        jtrsy.initialize("X", "X", 6, address(this), MemberListMock(address(0)));
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        vaults[JTRSY].initialize(address(this), address(jtrsy), HUSDC, 1e18, 0);
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        feeds[JTRSY].initialize(vaults[JTRSY], 18);
    }

    /// @dev A second run deploys nothing and moves nothing.
    function test_deployMissing_secondRunChangesNothing() public {
        address[13] memory proxies = _proxies();
        bytes32[13] memory codeHashes;
        for (uint256 i; i < proxies.length; ++i) {
            codeHashes[i] = proxies[i].codehash;
        }
        CentrifugeMocks.deployMissing();
        for (uint256 i; i < proxies.length; ++i) {
            assertEq(proxies[i].codehash, codeHashes[i], "same code");
        }
        assertEq(CentrifugeMocks.dejaaaFeed(), address(feeds[DEJAAA]), "same address");
    }

    /// @dev The multisig upgrades each mock; balances, memberships, the vault's checkpoint and the feed's binding
    ///      survive.
    function test_upgrade_ownerUpgradesAndStateSurvives() public {
        address member = makeAddr("member");
        vm.startPrank(OWNER);
        memberList.updateMember(address(jtrsy), member, type(uint64).max);
        jtrsy.mint(member, 1_000e6);
        dejaaa.mint(member, 2e18);
        vaults[JTRSY].setPrice(1.2e18);
        (uint256 priceBefore, uint256 computedAtBefore) = _read(JTRSY);
        (, int256 answerBefore,, uint256 updatedAtBefore,) = feeds[JTRSY].latestRoundData();

        IOssifiableProxy(address(memberList)).proxy__upgradeTo(address(new MemberListMock()));
        IOssifiableProxy(address(jtrsy)).proxy__upgradeTo(address(new ShareTokenMock()));
        IOssifiableProxy(address(dejaaa)).proxy__upgradeTo(address(new ShareTokenMock()));
        IOssifiableProxy(address(vaults[JTRSY])).proxy__upgradeTo(address(new CentrifugeVaultMock()));
        IOssifiableProxy(address(feeds[JTRSY])).proxy__upgradeTo(address(new ChainlinkFeedMock()));
        vm.stopPrank();

        assertTrue(memberList.isMember(address(jtrsy), member), "membership");
        assertEq(jtrsy.balanceOf(member), 1_000e6, "JTRSY balance");
        assertEq(dejaaa.balanceOf(member), 2e18, "deJAAA balance");
        assertEq(jtrsy.owner(), OWNER, "token owner");
        (uint256 priceAfter, uint256 computedAtAfter) = _read(JTRSY);
        assertEq(priceAfter, priceBefore, "price");
        assertEq(computedAtAfter, computedAtBefore, "computedAt");
        assertEq(vaults[JTRSY].owner(), OWNER, "vault owner");
        (, int256 answerAfter,, uint256 updatedAtAfter,) = feeds[JTRSY].latestRoundData();
        assertEq(answerAfter, answerBefore, "answer");
        assertEq(updatedAtAfter, updatedAtBefore, "updatedAt");
        assertEq(feeds[JTRSY].decimals(), 6, "feed decimals");
    }

    function testRevert_upgrade_notTheAdmin() public {
        address[13] memory proxies = _proxies();
        address implementation = address(new ShareTokenMock());
        for (uint256 i; i < proxies.length; ++i) {
            vm.expectRevert(OssifiableProxy.NotAdmin.selector);
            IOssifiableProxy(proxies[i]).proxy__upgradeTo(implementation);
        }
    }

    // ---
    // TOKENS AND MEMBER LIST
    // ---

    function test_tokens_keepNamesSymbolsAndDecimals() public view {
        _assertToken(jtrsy, "JTRSY (Hoodi mock)", "JTRSY", 6, address(memberList));
        _assertToken(jaaa, "JAAA (Hoodi mock)", "JAAA", 6, address(memberList));
        _assertToken(dejtrsy, "deJTRSY (Hoodi mock)", "deJTRSY", 18, address(0));
        _assertToken(dejaaa, "deJAAA (Hoodi mock)", "deJAAA", 18, address(0));
        assertEq(memberList.root(), OWNER, "the multisig is the root");
    }

    /// @dev A member receives JTRSY and JAAA until its membership ends; anyone else is refused.
    function test_memberList_admitsUntilValidUntil() public {
        address member = makeAddr("member");
        address outsider = makeAddr("outsider");
        uint64 validUntil = uint64(block.timestamp + 1 days);
        vm.startPrank(OWNER);
        memberList.updateMember(address(jtrsy), member, validUntil);
        memberList.updateMember(address(jaaa), member, validUntil);
        jtrsy.mint(member, 10e6);
        jaaa.mint(member, 10e6);
        vm.stopPrank();
        assertTrue(memberList.isMember(address(jtrsy), member), "member");
        assertFalse(memberList.isMember(address(jtrsy), outsider), "outsider");

        vm.prank(member);
        vm.expectRevert(abi.encodeWithSelector(ShareTokenMock.NotMember.selector, outsider));
        jtrsy.transfer(outsider, 1e6);

        vm.warp(validUntil);
        assertTrue(memberList.isMember(address(jaaa), member), "a member until validUntil, inclusive");
        vm.warp(uint256(validUntil) + 1);
        assertFalse(memberList.isMember(address(jaaa), member), "the membership ended");
        vm.prank(OWNER);
        vm.expectRevert(abi.encodeWithSelector(ShareTokenMock.NotMember.selector, member));
        jaaa.mint(member, 1e6);
    }

    function test_deTokens_acceptAnyReceiver() public {
        address anyone = makeAddr("anyone");
        address other = makeAddr("other");
        vm.startPrank(OWNER);
        dejtrsy.mint(anyone, 5e18);
        dejaaa.mint(anyone, 5e18);
        vm.stopPrank();
        vm.startPrank(anyone);
        dejtrsy.transfer(other, 1e18);
        dejaaa.transfer(other, 2e18);
        vm.stopPrank();
        assertEq(dejtrsy.balanceOf(other), 1e18, "deJTRSY");
        assertEq(dejaaa.balanceOf(other), 2e18, "deJAAA");
    }

    function testRevert_mint_notTheOwner() public {
        vm.expectRevert(ShareTokenMock.NotOwner.selector);
        dejtrsy.mint(address(this), 1e18);
    }

    function testRevert_updateMember_notTheRoot() public {
        vm.expectRevert(MemberListMock.NotRoot.selector);
        memberList.updateMember(address(jtrsy), address(this), type(uint64).max);
    }

    // ---
    // VAULTS AND FEEDS
    // ---

    /// @dev At deployment each vault takes hUSDC for its token and shows the token's 2026-11-22 price, computed and
    ///      posted at the deployment; each feed reads its vault at 6 decimals for JTRSY and JAAA and 18 for the
    ///      de-tokens, written at the deployment.
    function test_initialState_pricesAndRates() public view {
        Expected[4] memory classes = _initialClasses();
        for (uint256 i; i < classes.length; ++i) {
            CentrifugeVaultMock vault = vaults[i];
            assertEq(vault.share(), classes[i].share, "share");
            assertEq(vault.asset(), HUSDC, "asset");
            assertEq(vault.owner(), OWNER, "the multisig owns the vault");
            (uint256 price, uint256 computedAt) = _read(i);
            assertEq(price, classes[i].basePrice, "the 2026-11-22 price");
            assertEq(computedAt, DEPLOYED_AT, "computed at deployment");
            assertEq(vault.pricePostedAt(), DEPLOYED_AT, "posted at deployment");
            assertEq(vault.ratePerYear(), classes[i].ratePerYear, "the scripts' navAPR90d");

            assertEq(address(feeds[i].vault()), address(vault), "the feed's vault");
            assertEq(feeds[i].decimals(), classes[i].feedDecimals, "feed decimals");
            (uint80 roundId, int256 answer, uint256 startedAt, uint256 updatedAt, uint80 answeredInRound) =
                feeds[i].latestRoundData();
            assertEq(answer, int256(classes[i].basePrice / 10 ** (18 - classes[i].feedDecimals)), "answer");
            assertEq(updatedAt, DEPLOYED_AT, "written at deployment");
            assertEq(startedAt, updatedAt, "startedAt");
            assertEq(roundId, 1, "constant roundId");
            assertEq(answeredInRound, 1, "constant answeredInRound");
        }
        assertEq(feeds[JTRSY].HEARTBEAT(), HEARTBEAT, "Chainlink's NAV feed heartbeat");
    }

    /// @dev The vaults convert as the live vaults: a share rounds down to hUSDC units, and `10^(18 + shareDecimals −
    ///      6)` share units give the 18-decimal price; shares above `uint128` are refused.
    function test_convertToAssets_roundsDownLikeTheLiveVault() public {
        assertEq(vaults[JTRSY].convertToAssets(1e6), 1_122_900, "one JTRSY in hUSDC units");
        assertEq(vaults[JTRSY].convertToAssets(1e18), 1.1229e18, "1e18 JTRSY units: the 18-decimal price");
        assertEq(vaults[DEJTRSY].convertToAssets(1e18), 1_043_200, "one deJTRSY in hUSDC units");
        assertEq(vaults[DEJTRSY].convertToAssets(1e30), 1.0432e18, "1e30 deJTRSY units: the 18-decimal price");
        assertEq(vaults[DEJTRSY].convertToAssets(1e11), 0, "dust rounds down to zero");
        uint256 above = uint256(type(uint128).max) + 1;
        vm.expectRevert(abi.encodeWithSelector(SafeCast.SafeCastOverflowedUintDowncast.selector, 128, above));
        vaults[JTRSY].convertToAssets(above);
    }

    /// @dev Any share amount up to `uint128`, on any class: the value is shares × price × 10^6 / (10^shareDecimals ×
    ///      10^18), rounded down.
    function testFuzz_convertToAssets_isTheShareValueRoundedDown(uint128 shares, uint256 i) public view {
        i = bound(i, 0, 3);
        Expected memory c = _initialClasses()[i];
        uint256 expected = Math.mulDiv(shares, c.basePrice * 1e6, 10 ** c.shareDecimals * WAD);
        assertEq(vaults[i].convertToAssets(shares), expected, "rounded-down value");
    }

    /// @dev Every 37 minutes over 90 days, each vault shows the valuation that the calendar makes visible: the price
    ///      and the time match the recomputation, the four vaults share the time, the time never runs ahead of the
    ///      block or back, it is the deployment or a business day at 12:00, and the price moves only with it. A step
    ///      between valuations is their days of yield (one for Mon–Thu, three for Friday) within ±100 ppm of noise.
    ///      Each feed answers its vault's price at its decimals, written at the valuation's post and at each heartbeat
    ///      after it, so its write is never a heartbeat old and never goes back.
    function test_calendar_sweepOf90Days() public {
        Expected[4] memory classes = _initialClasses();
        uint256[4] memory lastComputedAt;
        uint256[4] memory lastPrice;
        uint256[4] memory lastUpdatedAt;
        uint256 valuationsSeen;
        for (uint256 t = DEPLOYED_AT; t < DEPLOYED_AT + 90 days; t += 37 minutes) {
            vm.warp(t);
            for (uint256 i; i < classes.length; ++i) {
                (uint256 price, uint256 computedAt) = _read(i);
                (uint256 expectedPrice, uint256 expectedAt, uint256 postedAt) = _expected(classes[i], t);
                assertEq(computedAt, expectedAt, "computedAt is the latest posted valuation");
                assertApproxEqAbs(price, expectedPrice, 2, "the valuation's price");
                assertLe(computedAt, t, "never ahead of the block");
                assertGe(computedAt, lastComputedAt[i], "never back");
                assertLe(t - computedAt, 5 days + 8 hours, "at most 5 days 8 hours old");
                (, uint256 firstComputedAt) = _read(JTRSY);
                assertEq(computedAt, firstComputedAt, "one batch for the four vaults");
                if (computedAt != DEPLOYED_AT) {
                    assertEq(computedAt % 1 days, 12 hours, "a 12:00 valuation");
                    assertTrue(_isBusinessDay(computedAt / 1 days), "on a business day");
                }
                if (computedAt == lastComputedAt[i]) {
                    assertEq(price, lastPrice[i], "the price moves only with it");
                } else if (lastComputedAt[i] > DEPLOYED_AT) {
                    _assertStepIsDaysOfYield(classes[i], lastComputedAt[i], lastPrice[i], computedAt, price);
                    if (i == 0) ++valuationsSeen;
                }
                (lastComputedAt[i], lastPrice[i]) = (computedAt, price);

                uint256 updatedAt = _assertFeed(i, classes[i], price, postedAt, t);
                assertLt(t - updatedAt, HEARTBEAT, "never a heartbeat old");
                assertGe(updatedAt, lastUpdatedAt[i], "the write never goes back");
                lastUpdatedAt[i] = updatedAt;
            }
        }
        assertGt(valuationsSeen, 50, "most of the 64 business days show");
    }

    /// @dev One vault read and one feed read stay bounded however long the vault runs without a checkpoint: after a
    ///      year they cost less than twice the same reads after a day, at the same weekday and hour.
    function test_gas_aReadAfterAYearCostsAsAfterADay() public {
        (uint256 vaultAfterADay, uint256 feedAfterADay) = _readGas(DEPLOYED_AT + 1 days + 13 hours);
        (uint256 vaultAfterAYear, uint256 feedAfterAYear) = _readGas(DEPLOYED_AT + 365 days + 13 hours);
        assertLt(vaultAfterAYear, 2 * vaultAfterADay, "a vault read after a year below twice one after a day");
        assertLt(feedAfterAYear, 2 * feedAfterADay, "a feed read after a year below twice one after a day");
    }

    /// @dev The gas of a JAAA vault read and a JAAA feed read at `time`, each timed after an untimed one, so the
    ///      accounts and slots it touches are warm in both measurements.
    function _readGas(uint256 time) private returns (uint256 vaultGas, uint256 feedGas) {
        vm.warp(time);
        vaults[JAAA].convertToAssets(1e18);
        uint256 before = gasleft();
        vaults[JAAA].convertToAssets(1e18);
        vaultGas = before - gasleft();
        feeds[JAAA].latestRoundData();
        before = gasleft();
        feeds[JAAA].latestRoundData();
        feedGas = before - gasleft();
    }

    // ---
    // KNOBS
    // ---

    /// @dev `setPrice` posts the price now and the calendar continues from it at the vault's rate; the feed writes it
    ///      now.
    function testFuzz_setPrice_calendarContinuesFromIt(uint256 price, uint32 delay, uint32 later) public {
        price = bound(price, 0, 10e18);
        vm.warp(DEPLOYED_AT + bound(delay, 0, 30 days));
        Expected memory c = _initialClasses()[JAAA];
        vm.expectEmit(address(vaults[JAAA]));
        emit CentrifugeVaultMock.PricePosted(price);
        vm.prank(OWNER);
        vaults[JAAA].setPrice(price);
        (uint256 shown, uint256 computedAt) = _read(JAAA);
        assertEq(shown, price, "the set price");
        assertEq(computedAt, block.timestamp, "computed now");
        _assertFeed(JAAA, c, price, block.timestamp, block.timestamp);

        (c.basePrice, c.baseTime) = (price, block.timestamp);
        vm.warp(block.timestamp + bound(later, 0, 20 days));
        _assertMatches(JAAA, c);
    }

    /// @dev `setRate` posts the shown price now and the calendar continues at the new rate.
    function testFuzz_setRate_calendarContinuesAtTheRate(int256 ratePerYear, uint32 delay, uint32 later) public {
        ratePerYear = bound(ratePerYear, -0.5e18, 0.5e18);
        vm.warp(DEPLOYED_AT + bound(delay, 0, 30 days));
        Expected memory c = _initialClasses()[JTRSY];
        _assertMatches(JTRSY, c);
        (uint256 shown,) = _read(JTRSY);
        vm.expectEmit(address(vaults[JTRSY]));
        emit CentrifugeVaultMock.PricePosted(shown);
        vm.prank(OWNER);
        vaults[JTRSY].setRate(ratePerYear);
        (uint256 price, uint256 computedAt) = _read(JTRSY);
        assertEq(price, shown, "the shown price");
        assertEq(computedAt, block.timestamp, "computed now");

        (c.basePrice, c.baseTime, c.ratePerYear) = (price, block.timestamp, ratePerYear);
        vm.warp(block.timestamp + bound(later, 0, 20 days));
        _assertMatches(JTRSY, c);
    }

    /// @dev A negative rate makes each valuation lower than the last: −10% a year is 274 ppm a day, above the noise.
    function test_setRate_negativeRateDeclinesEveryValuation() public {
        vm.prank(OWNER);
        vaults[DEJTRSY].setRate(-0.1e18);
        uint256 lastComputedAt;
        uint256 lastPrice = type(uint256).max;
        uint256 declines;
        uint256 start = block.timestamp;
        for (uint256 t = start; t < start + 30 days; t += 1 hours) {
            vm.warp(t);
            (uint256 price, uint256 computedAt) = _read(DEJTRSY);
            if (computedAt != lastComputedAt) {
                assertLt(price, lastPrice, "lower than the last");
                (lastComputedAt, lastPrice) = (computedAt, price);
                ++declines;
            }
        }
        assertGt(declines, 15, "a valuation most business days");
    }

    /// @dev A post at a valuation's 12:00 supersedes that valuation: the price stays the posted one until a later
    ///      valuation posts. Each business day of three weeks, the post lands on the valuation, and until 20:00 the
    ///      next day, by when a Mon–Thu valuation usually posts and before the next one can, the post is shown.
    function test_setPrice_atAValuationTimeSupersedesIt() public {
        Expected memory c = _initialClasses()[JTRSY];
        for (uint256 day = MONDAY / 1 days; day < MONDAY / 1 days + 21; ++day) {
            if (!_isBusinessDay(day)) continue;
            uint256 noon = day * 1 days + 12 hours;
            vm.warp(noon);
            vm.prank(OWNER);
            vaults[JTRSY].setPrice(1.2e18 + day);
            (c.basePrice, c.baseTime) = (1.2e18 + day, noon);
            for (uint256 t = noon; t < noon + 32 hours; t += 1 hours) {
                vm.warp(t);
                _assertMatches(JTRSY, c);
                (uint256 price, uint256 computedAt) = _read(JTRSY);
                assertEq(computedAt, noon, "the post, not the valuation at its time");
                assertEq(price, 1.2e18 + day, "the posted price");
            }
        }
    }

    /// @dev A decline past −100% floors the price at zero instead of reverting, so the oracles see `ZeroPrice`.
    function test_setRate_floorsAtZero() public {
        vm.prank(OWNER);
        vaults[JAAA].setRate(-10e18);
        vm.warp(block.timestamp + 40 days);
        (uint256 price,) = _read(JAAA);
        assertEq(price, 0, "floored at zero");
        (, int256 answer,,,) = feeds[JAAA].latestRoundData();
        assertEq(answer, 0, "the feed answers zero");
    }

    /// @dev While frozen nothing new is shown and the feed writes nothing; unfreezing returns to the unchanged calendar
    ///      with a catch-up step.
    function test_setFrozen_holdsThenCatchesUp() public {
        Expected memory c = _initialClasses()[DEJAAA];
        vm.warp(DEPLOYED_AT + 3 days);
        (uint256 frozenPrice, uint256 frozenAt) = _read(DEJAAA);
        vm.startPrank(OWNER);
        vaults[DEJAAA].setFrozen(true);
        (,,, uint256 frozenWrite,) = feeds[DEJAAA].latestRoundData();
        vm.warp(block.timestamp + 2 days);
        vaults[DEJAAA].setFrozen(true); // a second freeze keeps the first one's time
        vm.warp(block.timestamp + 6 days);
        (uint256 price, uint256 computedAt) = _read(DEJAAA);
        assertEq(price, frozenPrice, "the price holds");
        assertEq(computedAt, frozenAt, "the time holds");
        (,,, uint256 updatedAt,) = feeds[DEJAAA].latestRoundData();
        assertEq(updatedAt, frozenWrite, "the feed writes nothing");

        vaults[DEJAAA].setFrozen(false);
        vm.stopPrank();
        _assertMatches(DEJAAA, c);
        (price,) = _read(DEJAAA);
        assertGt(price, frozenPrice, "a catch-up step");
    }

    /// @dev `setPrice` on a frozen vault posts once and stays frozen there, and the feed's write is the post.
    function test_setPrice_onAFrozenVaultStaysFrozen() public {
        Expected memory c = _initialClasses()[JTRSY];
        vm.startPrank(OWNER);
        vaults[JTRSY].setFrozen(true);
        vm.warp(block.timestamp + 1 days);
        vaults[JTRSY].setPrice(1.3e18);
        uint256 setAt = block.timestamp;
        vm.warp(block.timestamp + 4 days);
        (uint256 price, uint256 computedAt) = _read(JTRSY);
        assertEq(price, 1.3e18, "the set price");
        assertEq(computedAt, setAt, "still frozen at it");
        _assertFeed(JTRSY, c, price, setAt, setAt);

        vaults[JTRSY].setFrozen(false);
        vm.stopPrank();
        (c.basePrice, c.baseTime) = (1.3e18, setAt);
        _assertMatches(JTRSY, c);
    }

    /// @dev While down, the vault's price reads and its feed's read revert `SourceDown`; the share and the asset still
    ///      resolve, and the other vaults stay up.
    function test_setDown_revertsReadsUntilCleared() public {
        Expected memory c = _initialClasses()[JAAA];
        CentrifugeVaultMock vault = vaults[JAAA];
        vm.prank(OWNER);
        vault.setDown(true);
        vm.expectRevert(CentrifugeVaultMock.SourceDown.selector);
        vault.convertToAssets(1e18);
        vm.expectRevert(CentrifugeVaultMock.SourceDown.selector);
        vault.priceLastUpdated();
        vm.expectRevert(CentrifugeVaultMock.SourceDown.selector);
        vault.pricePostedAt();
        vm.expectRevert(CentrifugeVaultMock.SourceDown.selector);
        feeds[JAAA].latestRoundData();
        assertEq(vault.share(), address(jaaa), "the share resolves");
        assertEq(vault.asset(), HUSDC, "the asset resolves");
        _read(JTRSY);
        feeds[JTRSY].latestRoundData();

        vm.prank(OWNER);
        vault.setDown(false);
        _assertMatches(JAAA, c);
    }

    function testRevert_knobs_notTheOwner() public {
        CentrifugeVaultMock vault = vaults[JTRSY];
        vm.expectRevert(CentrifugeVaultMock.NotOwner.selector);
        vault.setPrice(1e18);
        vm.expectRevert(CentrifugeVaultMock.NotOwner.selector);
        vault.setRate(0);
        vm.expectRevert(CentrifugeVaultMock.NotOwner.selector);
        vault.setFrozen(true);
        vm.expectRevert(CentrifugeVaultMock.NotOwner.selector);
        vault.setDown(true);
    }

    // ---
    // THROUGH THE ORACLES
    // ---

    /// @dev On a deJTRSY vault, as the Hoodi deJTRSY and deJAAA markets read it, each knob reaches
    ///      `CentrifugeNavOracle`: down as `SourceDown`, zero as `ZeroPrice`, 1% off as `PriceOutOfBounds` and a freeze
    ///      past 7 days as `StalePrice`.
    function test_scenarios_throughTheVaultOracle() public {
        CentrifugeVaultMock vault = vaults[DEJTRSY];
        CentrifugeNavOracle oracle = CentrifugeNavOracle(
            _proxy(address(new CentrifugeNavOracle(address(vault), VAULT_MAX_PRICE_AGE, HUSDC, address(dejtrsy))))
        );
        (uint256 price,) = _read(DEJTRSY);
        assertEq(oracle.PRICE_SCALE(), 1e6, "18-decimal share, 6-decimal hUSDC");
        assertEq(oracle.price(), price * 1e6, "the vault's price, scaled by 10^6");

        vm.startPrank(OWNER);
        vault.setDown(true);
        vm.expectRevert(CentrifugeVaultMock.SourceDown.selector);
        oracle.price();
        vault.setDown(false);
        _assertBoundsScenarios(vault, TrailingAnchorOracleBase(address(oracle)), price);

        vault.setPrice(price);
        vault.setFrozen(true);
        uint256 frozenAt = block.timestamp;
        vm.warp(block.timestamp + VAULT_MAX_PRICE_AGE + 1);
        vm.expectRevert(abi.encodeWithSelector(CentrifugeNavOracle.StalePrice.selector, frozenAt));
        oracle.price();
        vm.stopPrank();
    }

    /// @dev On the JTRSY feed, as the Hoodi JTRSY and JAAA markets read it, each knob reaches `ChainlinkOracle`:
    ///      down as `SourceDown`, zero as `ZeroPrice`, 1% off as `PriceOutOfBounds` and a freeze past 2 days as
    ///      `StalePrice`.
    function test_scenarios_throughTheFeedOracle() public {
        CentrifugeVaultMock vault = vaults[JTRSY];
        ChainlinkFeedMock feed = feeds[JTRSY];
        ChainlinkOracle oracle = ChainlinkOracle(
            _proxy(address(new ChainlinkOracle(address(feed), FEED_MAX_PRICE_AGE, HUSDC, address(jtrsy))))
        );
        (uint256 price,) = _read(JTRSY);
        (, int256 answer,,,) = feed.latestRoundData();
        assertEq(oracle.ANSWER_SCALE(), 1e12, "a 6-decimal answer");
        assertEq(oracle.PRICE_SCALE(), 1e18, "6-decimal share, 6-decimal hUSDC");
        assertEq(oracle.price(), uint256(answer) * 1e12 * 1e18, "the feed's answer, scaled to 18 and by 10^18");

        vm.startPrank(OWNER);
        vault.setDown(true);
        vm.expectRevert(CentrifugeVaultMock.SourceDown.selector);
        oracle.price();
        vault.setDown(false);
        _assertBoundsScenarios(vault, TrailingAnchorOracleBase(address(oracle)), price);

        vault.setPrice(price);
        vault.setFrozen(true);
        uint256 frozenAt = block.timestamp;
        vm.warp(block.timestamp + FEED_MAX_PRICE_AGE + 1);
        vm.expectRevert(abi.encodeWithSelector(ChainlinkOracle.StalePrice.selector, frozenAt));
        oracle.price();
        vm.stopPrank();
    }

    /// @dev A zero price reaches the oracle as `ZeroPrice`, and one 1% above or below as `PriceOutOfBounds`. The
    ///      owner is pranked.
    function _assertBoundsScenarios(CentrifugeVaultMock vault, TrailingAnchorOracleBase oracle, uint256 price)
        internal
    {
        vault.setPrice(0);
        vm.expectRevert(TrailingAnchorOracleBase.ZeroPrice.selector);
        oracle.price();
        vault.setPrice(price * 101 / 100);
        vm.expectPartialRevert(TrailingAnchorOracleBase.PriceOutOfBounds.selector);
        oracle.price();
        vault.setPrice(price * 99 / 100);
        vm.expectPartialRevert(TrailingAnchorOracleBase.PriceOutOfBounds.selector);
        oracle.price();
    }

    // ---
    // THE CALENDAR, RECOMPUTED
    // ---

    /// @dev The price and the times the calendar shows at `t` for a class: of the business-day valuations after the
    ///      checkpoint and posted by `t`, the latest, with its 12:00 and its posting time; with none, the checkpoint.
    function _expected(Expected memory c, uint256 t)
        internal
        pure
        returns (uint256 price, uint256 computedAt, uint256 postedAt)
    {
        (price, computedAt, postedAt) = (c.basePrice, c.baseTime, c.baseTime);
        for (uint256 day = t / 1 days; day + 12 > t / 1 days && day * 1 days + 12 hours > c.baseTime; --day) {
            if (_isBusinessDay(day) && _postedAt(day) <= t) {
                return (_valuationPrice(c, day), day * 1 days + 12 hours, _postedAt(day));
            }
        }
    }

    /// @dev basePrice × (1 + rate × (next business day's 12:00 − baseTime) / year) × (1 + noise),
    ///      floored at zero. The noise is drawn from the share token and the day.
    function _valuationPrice(Expected memory c, uint256 day) internal pure returns (uint256) {
        uint256 accruedUntil = _nextBusinessDay(day) * 1 days + 12 hours;
        int256 growth = c.ratePerYear * int256(accruedUntil - c.baseTime) / int256(YEAR);
        int256 noise = int256(uint256(keccak256(abi.encode(c.share, day))) % 101) - 50;
        if (int256(WAD) + growth <= 0) return 0;
        uint256 grown = Math.mulDiv(c.basePrice, uint256(int256(WAD) + growth), WAD);
        return Math.mulDiv(grown, uint256(1e6 + noise), 1e6);
    }

    /// @dev Posted on the posting day at 09:00 UTC plus up to 11 hours, both drawn from one hash of the day. Mon–Thu:
    ///      the next business day, or the one after at 10%; Friday: Monday at 60%, Sunday at 25%, Tuesday at 15%.
    function _postedAt(uint256 day) internal pure returns (uint256) {
        uint256 random = uint256(keccak256(abi.encode(day)));
        uint256 roll = random % 100;
        uint256 postDay;
        if (_weekday(day) == 4) postDay = day + (roll < 60 ? 3 : roll < 85 ? 2 : 4);
        else postDay = roll < 90 ? _nextBusinessDay(day) : _nextBusinessDay(_nextBusinessDay(day));
        return postDay * 1 days + 9 hours + (random >> 128) % 11 hours;
    }

    /// @dev 0 is Monday: 1970-01-01, day 0, was a Thursday.
    function _weekday(uint256 day) internal pure returns (uint256) {
        return (day + 3) % 7;
    }

    function _isBusinessDay(uint256 day) internal pure returns (bool) {
        return _weekday(day) < 5;
    }

    function _nextBusinessDay(uint256 day) internal pure returns (uint256 next) {
        next = day + 1;
        while (!_isBusinessDay(next)) ++next;
    }

    /// @dev The step from one shown valuation to the next is the yield of the days between their accrual ends, within
    ///      ±100 ppm of noise and 5 ppm of the linear growth's drift over 90 days.
    function _assertStepIsDaysOfYield(
        Expected memory c,
        uint256 fromAt,
        uint256 fromPrice,
        uint256 toAt,
        uint256 toPrice
    ) internal pure {
        uint256 accrualDays = _nextBusinessDay(toAt / 1 days) - _nextBusinessDay(fromAt / 1 days);
        int256 stepPpm = (int256(toPrice) - int256(fromPrice)) * 1e6 / int256(fromPrice);
        int256 yieldPpm = c.ratePerYear * int256(accrualDays) * 1e6 / int256(YEAR / 1 days) / int256(WAD);
        assertApproxEqAbs(stepPpm, yieldPpm, 105, "a step is its days of yield, within the noise");
    }

    // ---
    // HELPERS
    // ---

    function _initialClasses() internal view returns (Expected[4] memory classes) {
        classes[JTRSY] = Expected(address(jtrsy), 6, 6, 1.1229e18, DEPLOYED_AT, 0.0324992886213873e18);
        classes[JAAA] = Expected(address(jaaa), 6, 6, 1.0574e18, DEPLOYED_AT, 0.0424880703312439e18);
        classes[DEJTRSY] = Expected(address(dejtrsy), 18, 18, 1.0432e18, DEPLOYED_AT, 0.0324938300508362e18);
        classes[DEJAAA] = Expected(address(dejaaa), 18, 18, 1.0558e18, DEPLOYED_AT, 0.0424488074168849e18);
    }

    function _assertMatches(uint256 i, Expected memory c) internal view {
        (uint256 price, uint256 computedAt) = _read(i);
        (uint256 expectedPrice, uint256 expectedAt, uint256 postedAt) = _expected(c, block.timestamp);
        assertEq(computedAt, expectedAt, "computedAt by the calendar");
        assertApproxEqAbs(price, expectedPrice, 2, "price by the calendar");
        _assertFeed(i, c, price, postedAt, block.timestamp);
    }

    /// @dev The feed answers the vault's `price` at its decimals, written at `postedAt` and at each heartbeat after it
    ///      up to `clock`; returns the write.
    function _assertFeed(uint256 i, Expected memory c, uint256 price, uint256 postedAt, uint256 clock)
        internal
        view
        returns (uint256 updatedAt)
    {
        int256 answer;
        (, answer,, updatedAt,) = feeds[i].latestRoundData();
        assertEq(answer, int256(price / 10 ** (18 - c.feedDecimals)), "the vault's price at the feed's decimals");
        assertEq(updatedAt, postedAt + (clock - postedAt) / HEARTBEAT * HEARTBEAT, "written at the post and beats");
    }

    /// @dev The vault's 18-decimal price, its value of `10^(18 + shareDecimals − 6)` share units, and its stamp.
    function _read(uint256 i) internal view returns (uint256 price, uint256 computedAt) {
        uint8 shareDecimals = IERC20Metadata(vaults[i].share()).decimals();
        price = vaults[i].convertToAssets(10 ** (18 + shareDecimals - 6));
        computedAt = vaults[i].priceLastUpdated();
    }

    function _assertToken(ShareTokenMock token, string memory name, string memory symbol, uint8 decimals, address hook)
        internal
        view
    {
        assertEq(IERC20Metadata(address(token)).name(), name, "name");
        assertEq(IERC20Metadata(address(token)).symbol(), symbol, "symbol");
        assertEq(IERC20Metadata(address(token)).decimals(), decimals, "decimals");
        assertEq(address(token.hook()), hook, "hook");
        assertEq(token.owner(), OWNER, "the multisig mints");
    }

    function _proxies() internal view returns (address[13] memory) {
        return [
            address(memberList),
            address(jtrsy),
            address(jaaa),
            address(dejtrsy),
            address(dejaaa),
            address(vaults[JTRSY]),
            address(vaults[JAAA]),
            address(vaults[DEJTRSY]),
            address(vaults[DEJAAA]),
            address(feeds[JTRSY]),
            address(feeds[JAAA]),
            address(feeds[DEJTRSY]),
            address(feeds[DEJAAA])
        ];
    }

    function _implementation(address proxy) internal view returns (address) {
        return IOssifiableProxy(proxy).proxy__getImplementation();
    }

    /// @dev An oracle proxy over `implementation`, seeded at the current price with the working parameters.
    function _proxy(address implementation) internal returns (address) {
        return address(
            new OssifiableProxy(implementation, address(this), TrailingAnchorOracleModel.initializeCall(address(this)))
        );
    }
}
