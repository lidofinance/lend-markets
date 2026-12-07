// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";

import {CentrifugeNavOracle, ICentrifugeVault} from "../../../src/oracle/CentrifugeNavOracle.sol";
import {ForkCollateralIssuer} from "./ForkCollateralIssuer.sol";

/// @dev A Centrifuge share token's transfer hook, and the hook's member list.
interface ICentrifugeShareToken {
    function hook() external view returns (address);
}

interface ICentrifugeMemberHook {
    function root() external view returns (address);
    function updateMember(address token, address user, uint64 validUntil) external;
}

/// @notice Centrifuge: a share class's price in its vault, and share tokens whose transfer hook may keep a member list,
///         the allowlist of the accounts that may receive the token. The vault stamps its price with the time it was
///         computed, so the price goes stale `MAX_PRICE_AGE` after its publication.
contract ForkCollateralIssuerCentrifuge is ForkCollateralIssuer {
    /// @dev The collateral's hook when it keeps a member list; zero otherwise.
    ICentrifugeMemberHook private immutable MEMBER_LIST;

    constructor(address oracle, address collateral)
        ForkCollateralIssuer(
            oracle,
            collateral,
            address(CentrifugeNavOracle(oracle).VAULT()),
            abi.encodeCall(ICentrifugeVault.convertToAssets, (1e36 / CentrifugeNavOracle(oracle).PRICE_SCALE()))
        )
    {
        MEMBER_LIST = _memberList(collateral);
    }

    /// @notice The hook's root adds `account` to the member list, when the collateral keeps one.
    function addToAllowlist(address account) public override {
        if (address(MEMBER_LIST) == address(0)) return;
        vm.prank(MEMBER_LIST.root());
        MEMBER_LIST.updateMember(COLLATERAL, account, type(uint64).max);
    }

    /// @dev The vault publishes `value`, computed now.
    function _publish(uint256 value) internal override {
        super._publish(value);
        vm.mockCall(
            PRICE_SOURCE,
            abi.encodeCall(ICentrifugeVault.priceLastUpdated, ()),
            abi.encode(SafeCast.toUint64(block.timestamp))
        );
    }

    /// @dev The hook of `collateral` when it keeps a member list; zero otherwise.
    function _memberList(address collateral) private view returns (ICentrifugeMemberHook) {
        (bool ok, bytes memory returned) = collateral.staticcall(abi.encodeCall(ICentrifugeShareToken.hook, ()));
        if (!ok || returned.length != 32) return ICentrifugeMemberHook(address(0));
        ICentrifugeMemberHook hook = abi.decode(returned, (ICentrifugeMemberHook));
        (ok, returned) = address(hook).staticcall(abi.encodeCall(ICentrifugeMemberHook.root, ()));
        return ok && returned.length == 32 ? hook : ICentrifugeMemberHook(address(0));
    }
}
