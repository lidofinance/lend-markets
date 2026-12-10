// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {Script, console2} from "forge-std/Script.sol";

import {RecordedProtocol} from "../lib/RecordedProtocol.sol";
import {
    EasyTrackMotions,
    IEasyTrack,
    IEVMScriptExecutor,
    IMotionSafe,
    Motion,
    MotionSafeTransaction
} from "./EasyTrackMotions.sol";

/// @notice The base of a motion script: one or more Easy Track motions of one chain, created by one Safe transaction of
///         their shared trusted caller. A script gives `chainId()`, its motions and, once the Safe has created them,
///         their ids. Each entry point refuses another chain.
///         - `printSafeTransaction` prints the Transaction Builder batch to import and the hashes to sign. It refuses
///           an unregistered factory, and motions already created, pinned or in flight, so that a second transaction
///           would not create them again.
///         - `findOnChain` prints the motions in flight.
///         - `enactOnNode` enacts them on an Anvil fork the script runs against, and `enactInProcess` on the fork of a
///           test; with ids given, both fail unless exactly those motions are in flight. CI enacts every pending script
///           of the network as one set, with `PendingMotions`.
abstract contract MotionBase is Script {
    error WrongChain(uint256 expected, uint256 actual);
    /// @notice The script gives motion `motionId` for its motion `index`, but the motion in flight for it is `found`.
    error PinnedMotionDiffers(uint256 index, uint256 motionId, uint256 found);
    /// @notice The script's motion `index` is already in flight as motion `motionId`.
    error MotionAlreadyCreated(uint256 index, uint256 motionId);
    /// @notice Easy Track does not register `factory`.
    error FactoryNotRegistered(address factory);

    /// @notice The chain of the motions.
    function chainId() public pure virtual returns (uint256);

    /// @notice The ids of the motions once the Safe has created them, in the script's order; empty before.
    function motionIds() public pure virtual returns (uint256[] memory) {}

    /// @notice The motions, in the order the Safe creates them.
    function _motions() internal virtual returns (Motion[] memory);

    /// @notice Prints the Safe transaction at the Safe's current nonce.
    function printSafeTransaction() external {
        _checkChain();
        IEasyTrack easyTrack = _easyTrack();
        Motion[] memory motions = _motions();
        _checkNotCreated(easyTrack, motions);
        _print(easyTrack, motions, IMotionSafe(EasyTrackMotions.trustedCaller(motions)).nonce());
    }

    /// @notice Prints the Safe transaction at `nonce`, for a Safe with other transactions queued before it.
    function printSafeTransaction(uint256 nonce) external {
        _checkChain();
        IEasyTrack easyTrack = _easyTrack();
        Motion[] memory motions = _motions();
        _checkNotCreated(easyTrack, motions);
        _print(easyTrack, motions, nonce);
    }

    /// @notice The Safe transaction at `nonce` and its EIP-712 domain hash, message hash and safeTxHash.
    function safeTransaction(uint256 nonce)
        external
        returns (MotionSafeTransaction memory t, bytes32 domainHash, bytes32 messageHash, bytes32 safeTxHash)
    {
        _checkChain();
        t = EasyTrackMotions.safeTransaction(_easyTrack(), _motions());
        (domainHash, messageHash, safeTxHash) = EasyTrackMotions.safeHashes(t, nonce);
    }

    /// @notice Prints each motion's id in flight, zero for one not created.
    function findOnChain() external returns (uint256[] memory ids) {
        _checkChain();
        ids = EasyTrackMotions.inFlight(_easyTrack(), _motions());
        for (uint256 i; i < ids.length; ++i) {
            console2.log(string.concat("motion ", vm.toString(i), ": ", vm.toString(ids[i])));
        }
    }

    /// @notice Each motion's factory and calldata, in the script's order, and its id in flight, zero for one not
    ///         created.
    function getMotions()
        external
        returns (address[] memory factories, bytes[] memory calldatas, uint256[] memory ids)
    {
        _checkChain();
        Motion[] memory motions = _motions();
        ids = EasyTrackMotions.inFlight(_easyTrack(), motions);
        factories = new address[](motions.length);
        calldatas = new bytes[](motions.length);
        for (uint256 i; i < motions.length; ++i) {
            factories[i] = motions[i].factory;
            calldatas[i] = motions[i].motionCalldata;
        }
    }

    function enactOnNode() external returns (uint256[] memory ids) {
        _checkChain();
        IEasyTrack easyTrack = _easyTrack();
        Motion[] memory motions = _motions();
        uint256[] memory found = EasyTrackMotions.inFlight(easyTrack, motions);
        _checkPinned(found);
        ids = EasyTrackMotions.enactOnNode(easyTrack, motions, found);
        for (uint256 i; i < ids.length; ++i) {
            console2.log(string.concat("enacted motion ", vm.toString(ids[i])));
        }
    }

    function enactInProcess() external returns (uint256[] memory ids) {
        _checkChain();
        IEasyTrack easyTrack = _easyTrack();
        Motion[] memory motions = _motions();
        uint256[] memory found = EasyTrackMotions.inFlight(easyTrack, motions);
        _checkPinned(found);
        ids = EasyTrackMotions.enactInProcess(easyTrack, motions, found);
    }

    function _print(IEasyTrack easyTrack, Motion[] memory motions, uint256 nonce) private view {
        MotionSafeTransaction memory t = EasyTrackMotions.safeTransaction(easyTrack, motions);
        (bytes32 domainHash, bytes32 messageHash, bytes32 safeTxHash) = EasyTrackMotions.safeHashes(t, nonce);
        string memory calls;
        for (uint256 i; i < motions.length; ++i) {
            calls = string.concat(
                calls,
                i == 0 ? "" : ",",
                '{"to":"',
                vm.toString(address(easyTrack)),
                '","value":"0","data":"',
                vm.toString(EasyTrackMotions.createCall(motions[i])),
                '","contractMethod":null,"contractInputsValues":null}'
            );
        }
        console2.log(
            string.concat(
                '{"version":"1.0","chainId":"',
                vm.toString(block.chainid),
                '","meta":{"name":"Lido Lend Easy Track motions","createdFromSafeAddress":"',
                vm.toString(t.safe),
                '"},"transactions":[',
                calls,
                "]}"
            )
        );
        console2.log("Safe:", t.safe);
        console2.log("Safe nonce:", nonce);
        console2.log("to:", t.to);
        console2.log("operation:", t.operation);
        console2.log("data:", vm.toString(t.data));
        console2.log("domain hash:", vm.toString(domainHash));
        console2.log("message hash:", vm.toString(messageHash));
        console2.log("safeTxHash:", vm.toString(safeTxHash));
    }

    function _checkPinned(uint256[] memory found) private pure {
        uint256[] memory pinned = motionIds();
        if (pinned.length == 0) return;
        for (uint256 i; i < found.length; ++i) {
            if (i >= pinned.length || found[i] != pinned[i]) {
                revert PinnedMotionDiffers(i, i < pinned.length ? pinned[i] : 0, found[i]);
            }
        }
    }

    /// @dev A Safe transaction is printed only for registered factories and motions not created yet: none pinned, as
    ///      a created one is, and none in flight. An enacted motion leaves the motions in flight but stays pinned.
    function _checkNotCreated(IEasyTrack easyTrack, Motion[] memory motions) private {
        for (uint256 i; i < motions.length; ++i) {
            if (!easyTrack.isEVMScriptFactory(motions[i].factory)) revert FactoryNotRegistered(motions[i].factory);
        }
        uint256[] memory pinned = motionIds();
        if (pinned.length != 0) revert MotionAlreadyCreated(0, pinned[0]);
        uint256[] memory found = EasyTrackMotions.inFlight(easyTrack, motions);
        for (uint256 i; i < found.length; ++i) {
            if (found[i] != 0) revert MotionAlreadyCreated(i, found[i]);
        }
    }

    function _checkChain() private view {
        if (block.chainid != chainId()) revert WrongChain(chainId(), block.chainid);
    }

    function _easyTrack() private returns (IEasyTrack) {
        return IEasyTrack(IEVMScriptExecutor(RecordedProtocol.current().executor).easyTrack());
    }
}
