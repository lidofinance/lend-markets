// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {ERC20Upgradeable} from "@openzeppelin/contracts-upgradeable/token/ERC20/ERC20Upgradeable.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {WAD} from "../../../src/libs/Constants.sol";
import {OssifiableProxy} from "../../../src/proxy/OssifiableProxy.sol";

/// @notice Hoodi mock of a Centrifuge member list: the accounts that may receive a share token, kept by its root.
contract MemberListMock layout at erc7201("lido.lend.storage.hoodi.MemberListMock") is Initializable {
    error NotRoot();

    address public root;
    mapping(address token => mapping(address user => uint64)) public validUntil;

    constructor() {
        _disableInitializers();
    }

    function initialize(address root_) external initializer {
        root = root_;
    }

    function updateMember(address token, address user, uint64 validUntil_) external {
        if (msg.sender != root) revert NotRoot();
        validUntil[token][user] = validUntil_;
    }

    function isMember(address token, address user) external view returns (bool) {
        return validUntil[token][user] >= block.timestamp;
    }
}

/// @notice Hoodi mock of a Centrifuge share token that its owner mints. With a member list, only a member receives it,
///         as JTRSY and JAAA; without one, anyone does, as deJTRSY and deJAAA.
contract ShareTokenMock layout at erc7201("lido.lend.storage.hoodi.ShareTokenMock") is ERC20Upgradeable {
    error NotOwner();
    error NotMember(address account);

    address public owner;
    MemberListMock public hook;
    uint8 private _decimals;

    constructor() {
        _disableInitializers();
    }

    function initialize(string memory name, string memory symbol, uint8 decimals_, address owner_, MemberListMock hook_)
        external
        initializer
    {
        __ERC20_init(name, symbol);
        (owner, hook, _decimals) = (owner_, hook_, decimals_);
    }

    function mint(address to, uint256 amount) external {
        if (msg.sender != owner) revert NotOwner();
        _mint(to, amount);
    }

    function decimals() public view override returns (uint8) {
        return _decimals;
    }

    function _update(address from, address to, uint256 value) internal override {
        if (address(hook) != address(0) && to != address(0) && !hook.isMember(address(this), to)) revert NotMember(to);
        super._update(from, to, value);
    }
}

/// @notice Hoodi mock of a share class's Centrifuge vault. It repeats the mainnet price calendar from the block time,
///         with no transactions: one valuation per business day at 12:00 UTC, accrued to the next business day, posted
///         on a later day between 09:00 and 20:00 UTC. The latest posted valuation is the share price, and its 12:00
///         the time it was computed. The four vaults post together, as mainnet's batch does. The owner moves the price
///         with four knobs: `setPrice`, `setRate`, `setFrozen` and `setDown`.
contract CentrifugeVaultMock layout at erc7201("lido.lend.storage.hoodi.CentrifugeVaultMock") is Initializable {
    /// @dev 0 is Monday.
    uint256 private constant FRIDAY = 4;
    /// @dev Business days searched back for the latest posted valuation; one is posted at most four days after it.
    uint256 private constant LOOKBACK = 7;
    /// @dev Each valuation's level moves by up to ±50 ppm, which gives mainnet's spread of daily steps.
    uint256 private constant NOISE_PPM = 50;

    error NotOwner();
    error SourceDown();

    /// @notice A knob posted `price`, 18 decimals of the asset per share.
    event PricePosted(uint256 price);

    address public owner;
    address public share;
    address public asset;
    uint256 private shareUnit;
    uint256 private assetUnit;
    /// @notice The price that the last knob or the initialization posted, 18 decimals of the asset per share.
    uint256 public basePrice;
    /// @notice The time of that post. Only valuations after it are shown.
    uint256 public baseTime;
    /// @notice Linear growth from `baseTime`, WAD; negative for a decline.
    int256 public ratePerYear;
    /// @notice While nonzero, the calendar's clock, so no later valuation shows.
    uint256 public frozenAt;
    /// @notice While set, the price reads revert.
    bool public down;

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner();
        _;
    }

    constructor() {
        _disableInitializers();
    }

    function initialize(address owner_, address share_, address asset_, uint256 price, int256 ratePerYear_)
        external
        initializer
    {
        (owner, share, asset, ratePerYear) = (owner_, share_, asset_, ratePerYear_);
        (shareUnit, assetUnit) = (10 ** IERC20Metadata(share_).decimals(), 10 ** IERC20Metadata(asset_).decimals());
        (basePrice, baseTime) = (price, block.timestamp);
    }

    /// @notice Posts `price` now; later valuations grow from it. A frozen vault stays frozen at this post.
    function setPrice(uint256 price) external onlyOwner {
        _post(price);
    }

    /// @notice Posts the shown price now; later valuations grow from it at `ratePerYear_`.
    function setRate(int256 ratePerYear_) external onlyOwner {
        (uint256 price,,) = _shown();
        ratePerYear = ratePerYear_;
        _post(price);
    }

    /// @notice Stops later valuations from showing, so the price ages; unfreezing returns to the calendar at once.
    function setFrozen(bool frozen) external onlyOwner {
        if (!frozen) frozenAt = 0;
        else if (frozenAt == 0) frozenAt = block.timestamp;
    }

    /// @notice While `down_`, the price reads revert `SourceDown`.
    function setDown(bool down_) external onlyOwner {
        down = down_;
    }

    /// @notice The value of `shares` in the asset at the shown price, rounded down, as the live vault converts; it
    ///         takes `shares` up to `uint128`.
    function convertToAssets(uint256 shares) external view returns (uint256) {
        (uint256 price,,) = _read();
        return Math.mulDiv(SafeCast.toUint128(shares), price * assetUnit, shareUnit * WAD);
    }

    /// @notice When the shown price was computed.
    function priceLastUpdated() external view returns (uint64) {
        (, uint256 computedAt,) = _read();
        return SafeCast.toUint64(computedAt);
    }

    /// @notice When the shown price was posted, which the vault's feed reports as its write time.
    function pricePostedAt() external view returns (uint256 postedAt) {
        (,, postedAt) = _read();
    }

    /// @notice The calendar's clock: the block time, or the time of the freeze.
    function clock() public view returns (uint256) {
        return frozenAt == 0 ? block.timestamp : frozenAt;
    }

    /// @dev A post while frozen moves the freeze to it, so the clock never runs behind the post.
    function _post(uint256 price) private {
        (basePrice, baseTime) = (price, block.timestamp);
        if (frozenAt != 0) frozenAt = block.timestamp;
        emit PricePosted(price);
    }

    function _read() private view returns (uint256 price, uint256 computedAt, uint256 postedAt) {
        if (down) revert SourceDown();
        return _shown();
    }

    /// @dev Of the valuations after the checkpoint and posted by the clock, the latest; with none, the checkpoint. The
    ///      search goes back from today, so a late valuation that a later one overtook is never shown.
    function _shown() private view returns (uint256 price, uint256 computedAt, uint256 postedAt) {
        uint256 now_ = clock();
        uint256 day = _businessDayAtOrBefore(now_ / 1 days);
        for (uint256 i; i < LOOKBACK; ++i) {
            uint256 valuedAt = day * 1 days + 12 hours;
            if (valuedAt <= baseTime) break;
            postedAt = _postedAt(day);
            if (postedAt <= now_) return (_valuation(day), valuedAt, postedAt);
            day = _previousBusinessDay(day);
        }
        return (basePrice, baseTime, baseTime);
    }

    /// @dev basePrice × (1 + rate × (the next business day's 12:00 − baseTime) / 365 days) × (1 ± up to 50 ppm),
    ///      floored at zero. Friday's valuation thus carries the weekend's yield.
    function _valuation(uint256 day) private view returns (uint256) {
        uint256 accruedUntil = _nextBusinessDay(day) * 1 days + 12 hours;
        int256 growth = ratePerYear * SafeCast.toInt256(accruedUntil - baseTime) / int256(365 days);
        if (growth <= -int256(WAD)) return 0;
        uint256 noise = uint256(keccak256(abi.encode(share, day))) % (2 * NOISE_PPM + 1);
        uint256 grown = Math.mulDiv(basePrice, uint256(int256(WAD) + growth), WAD);
        return Math.mulDiv(grown, 1e6 - NOISE_PPM + noise, 1e6);
    }

    /// @dev The posting day at 09:00 UTC plus up to 11 hours, at mainnet's odds: a Mon–Thu valuation the next
    ///      business day, or the one after at 10%; Friday's on Monday at 60%, Sunday at 25%, Tuesday at 15%.
    function _postedAt(uint256 day) private pure returns (uint256) {
        uint256 random = uint256(keccak256(abi.encode(day)));
        uint256 roll = random % 100;
        uint256 postDay;
        if (_weekday(day) == FRIDAY) postDay = day + (roll < 60 ? 3 : roll < 85 ? 2 : 4);
        else postDay = _nextBusinessDay(roll < 90 ? day : _nextBusinessDay(day));
        return postDay * 1 days + 9 hours + (random >> 128) % 11 hours;
    }

    /// @dev Day 0, 1970-01-01, was a Thursday.
    function _weekday(uint256 day) private pure returns (uint256) {
        return (day + 3) % 7;
    }

    function _businessDayAtOrBefore(uint256 day) private pure returns (uint256) {
        uint256 weekday = _weekday(day);
        return weekday <= FRIDAY ? day : day - (weekday - FRIDAY);
    }

    /// @dev `day` is a business day.
    function _previousBusinessDay(uint256 day) private pure returns (uint256) {
        return day - (_weekday(day) == 0 ? 3 : 1);
    }

    /// @dev `day` is a business day.
    function _nextBusinessDay(uint256 day) private pure returns (uint256) {
        return day + (_weekday(day) == FRIDAY ? 3 : 1);
    }
}

/// @notice Hoodi mock of a feed with Chainlink's aggregator interface over one vault mock, as the live feeds publish
///         Centrifuge's share price. The answer is the vault's price at `decimals`, rounded down. It is written when
///         the vault posts it and again every `HEARTBEAT` while the vault's clock runs.
contract ChainlinkFeedMock layout at erc7201("lido.lend.storage.hoodi.ChainlinkFeedMock") is Initializable {
    /// @notice The heartbeat of Chainlink's JTRSY and JAAA NAV feeds.
    uint256 public constant HEARTBEAT = 27 hours;

    CentrifugeVaultMock public vault;
    uint8 public decimals;
    /// @dev The share units whose value in the asset is the vault's 18-decimal price.
    uint256 private priceShares;

    constructor() {
        _disableInitializers();
    }

    function initialize(CentrifugeVaultMock vault_, uint8 decimals_) external initializer {
        (vault, decimals) = (vault_, decimals_);
        uint8 shareDecimals = IERC20Metadata(vault_.share()).decimals();
        priceShares = 10 ** (18 + shareDecimals - IERC20Metadata(vault_.asset()).decimals());
    }

    /// @notice The vault's price at `decimals` and its last write. The round fields are constants.
    function latestRoundData()
        external
        view
        returns (uint80 roundId, int256 answer, uint256 startedAt, uint256 updatedAt, uint80 answeredInRound)
    {
        answer = SafeCast.toInt256(vault.convertToAssets(priceShares) / 10 ** (18 - decimals));
        uint256 postedAt = vault.pricePostedAt();
        updatedAt = postedAt + (vault.clock() - postedAt) / HEARTBEAT * HEARTBEAT;
        return (1, answer, updatedAt, updatedAt, 1);
    }
}

/// @notice The Hoodi Centrifuge mocks:
///         - a member list, with JTRSY and JAAA on it and plain deJTRSY and deJAAA;
///         - a vault per token, whose asset is hUSDC, starting at the token's mainnet price of 2026-11-22 and growing
///           at its market script's `navAPR90d`;
///         - a feed over each vault, with 6 decimals for JTRSY and JAAA and 18 for deJTRSY and deJAAA, as on mainnet.
///         Each is an `OssifiableProxy` that the Hoodi multisig administers, at its CREATE2 address through the
///         deterministic deployer, so the market scripts know it before it is deployed. That address depends on the
///         implementation's code: record it once deployed, before an implementation changes.
library CentrifugeMocks {
    address internal constant CREATE2_DEPLOYER = 0x4e59b44847b379578588920cA78FbF26c0B4956C;
    /// @dev The Hoodi test multisig: the proxies' admin, the member list's root and the vaults' and tokens' owner. It
    /// is part of each proxy's creation code, so the scripts, the tests and the deploy share one set of addresses.
    address internal constant OWNER = 0xA6b2dbCCE7895347A62b4409d29bA7ce29A74655;
    /// @dev hUSDC: the vaults' asset and the Centrifuge markets' loan token.
    address internal constant HUSDC = 0x97bb030B93faF4684eAC76bA0bf3be5ec7140F36;

    /// @dev Each vault's starting price, the token's mainnet price of 2026-11-22, and its rate, the market script's
    ///      `navAPR90d`: the token's NAV APR over 2026-08-21 to 2026-11-19.
    uint256 internal constant JTRSY_PRICE = 1.1229e18;
    int256 internal constant JTRSY_RATE = 0.0324992886213873e18;
    uint256 internal constant JAAA_PRICE = 1.0574e18;
    int256 internal constant JAAA_RATE = 0.0424880703312439e18;
    uint256 internal constant DEJTRSY_PRICE = 1.0432e18;
    int256 internal constant DEJTRSY_RATE = 0.0324938300508362e18;
    uint256 internal constant DEJAAA_PRICE = 1.0558e18;
    int256 internal constant DEJAAA_RATE = 0.0424488074168849e18;

    function memberList() internal pure returns (address) {
        return _address("member-list", _memberListCode());
    }

    function jtrsy() internal pure returns (address) {
        return _address("JTRSY", _tokenCode("JTRSY", 6, memberList()));
    }

    function jaaa() internal pure returns (address) {
        return _address("JAAA", _tokenCode("JAAA", 6, memberList()));
    }

    function dejtrsy() internal pure returns (address) {
        return _address("deJTRSY", _tokenCode("deJTRSY", 18, address(0)));
    }

    function dejaaa() internal pure returns (address) {
        return _address("deJAAA", _tokenCode("deJAAA", 18, address(0)));
    }

    function jtrsyVault() internal pure returns (address) {
        return _address("JTRSY.vault", _vaultCode(jtrsy(), JTRSY_PRICE, JTRSY_RATE));
    }

    function jaaaVault() internal pure returns (address) {
        return _address("JAAA.vault", _vaultCode(jaaa(), JAAA_PRICE, JAAA_RATE));
    }

    function dejtrsyVault() internal pure returns (address) {
        return _address("deJTRSY.vault", _vaultCode(dejtrsy(), DEJTRSY_PRICE, DEJTRSY_RATE));
    }

    function dejaaaVault() internal pure returns (address) {
        return _address("deJAAA.vault", _vaultCode(dejaaa(), DEJAAA_PRICE, DEJAAA_RATE));
    }

    function jtrsyFeed() internal pure returns (address) {
        return _address("JTRSY.feed", _feedCode(jtrsyVault(), 6));
    }

    function jaaaFeed() internal pure returns (address) {
        return _address("JAAA.feed", _feedCode(jaaaVault(), 6));
    }

    function dejtrsyFeed() internal pure returns (address) {
        return _address("deJTRSY.feed", _feedCode(dejtrsyVault(), 18));
    }

    function dejaaaFeed() internal pure returns (address) {
        return _address("deJAAA.feed", _feedCode(dejaaaVault(), 18));
    }

    function memberListImplementation() internal pure returns (address) {
        return _address("impl.member-list", type(MemberListMock).creationCode);
    }

    function shareTokenImplementation() internal pure returns (address) {
        return _address("impl.share-token", type(ShareTokenMock).creationCode);
    }

    function vaultImplementation() internal pure returns (address) {
        return _address("impl.vault", type(CentrifugeVaultMock).creationCode);
    }

    function feedImplementation() internal pure returns (address) {
        return _address("impl.feed", type(ChainlinkFeedMock).creationCode);
    }

    /// @notice Deploys each implementation and proxy that has no code yet at its address: the tokens before their
    ///         vaults and the vaults before their feeds, since each initialization reads the one before.
    function deployMissing() internal {
        _deploy("impl.member-list", type(MemberListMock).creationCode);
        _deploy("impl.share-token", type(ShareTokenMock).creationCode);
        _deploy("impl.vault", type(CentrifugeVaultMock).creationCode);
        _deploy("impl.feed", type(ChainlinkFeedMock).creationCode);
        _deploy("member-list", _memberListCode());
        _deploy("JTRSY", _tokenCode("JTRSY", 6, memberList()));
        _deploy("JAAA", _tokenCode("JAAA", 6, memberList()));
        _deploy("deJTRSY", _tokenCode("deJTRSY", 18, address(0)));
        _deploy("deJAAA", _tokenCode("deJAAA", 18, address(0)));
        _deploy("JTRSY.vault", _vaultCode(jtrsy(), JTRSY_PRICE, JTRSY_RATE));
        _deploy("JAAA.vault", _vaultCode(jaaa(), JAAA_PRICE, JAAA_RATE));
        _deploy("deJTRSY.vault", _vaultCode(dejtrsy(), DEJTRSY_PRICE, DEJTRSY_RATE));
        _deploy("deJAAA.vault", _vaultCode(dejaaa(), DEJAAA_PRICE, DEJAAA_RATE));
        _deploy("JTRSY.feed", _feedCode(jtrsyVault(), 6));
        _deploy("JAAA.feed", _feedCode(jaaaVault(), 6));
        _deploy("deJTRSY.feed", _feedCode(dejtrsyVault(), 18));
        _deploy("deJAAA.feed", _feedCode(dejaaaVault(), 18));
    }

    function _memberListCode() private pure returns (bytes memory) {
        return _proxyCode(memberListImplementation(), abi.encodeCall(MemberListMock.initialize, (OWNER)));
    }

    function _tokenCode(string memory symbol, uint8 decimals, address hook) private pure returns (bytes memory) {
        return _proxyCode(
            shareTokenImplementation(),
            abi.encodeCall(
                ShareTokenMock.initialize,
                (string.concat(symbol, " (Hoodi mock)"), symbol, decimals, OWNER, MemberListMock(hook))
            )
        );
    }

    function _vaultCode(address share, uint256 price, int256 ratePerYear) private pure returns (bytes memory) {
        return _proxyCode(
            vaultImplementation(),
            abi.encodeCall(CentrifugeVaultMock.initialize, (OWNER, share, HUSDC, price, ratePerYear))
        );
    }

    function _feedCode(address vault, uint8 decimals) private pure returns (bytes memory) {
        return _proxyCode(
            feedImplementation(), abi.encodeCall(ChainlinkFeedMock.initialize, (CentrifugeVaultMock(vault), decimals))
        );
    }

    function _proxyCode(address implementation, bytes memory initialization) private pure returns (bytes memory) {
        return abi.encodePacked(type(OssifiableProxy).creationCode, abi.encode(implementation, OWNER, initialization));
    }

    function _address(string memory name, bytes memory code) private pure returns (address) {
        bytes32 hash = keccak256(abi.encodePacked(bytes1(0xff), CREATE2_DEPLOYER, _salt(name), keccak256(code)));
        return address(uint160(uint256(hash)));
    }

    function _deploy(string memory name, bytes memory code) private {
        address target = _address(name, code);
        if (target.code.length != 0) return;
        (bool ok,) = CREATE2_DEPLOYER.call(abi.encodePacked(_salt(name), code));
        require(ok && target.code.length != 0, string.concat("CentrifugeMocks: ", name, " not deployed"));
    }

    function _salt(string memory name) private pure returns (bytes32) {
        return keccak256(bytes(string.concat("lido-lend.hoodi.centrifuge-mock.", name)));
    }
}
