// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {Script, console2} from "forge-std/Script.sol";
import {Vm} from "forge-std/Vm.sol";

import {ILidoLend} from "@lido-lend/src/interfaces/ILidoLend.sol";
import {MarketParams} from "@lido-lend/src/interfaces/IMorpho.sol";
import {MarketParamsLib} from "@lido-lend/src/libraries/MarketParamsLib.sol";

import {DeployMarketBase} from "../deploy/DeployMarketBase.s.sol";
import {ActivationParams} from "../lib/MarketDeployer.sol";
import {RecordedProtocol} from "../lib/RecordedProtocol.sol";
import {EasyTrackMotions, IEasyTrack, IEVMScriptExecutor} from "./EasyTrackMotions.sol";
import {MotionBase} from "./MotionBase.s.sol";

/// @notice The pending motion scripts of the chain in use, `script/motions/<network>/pending/` in name order, enacted
///         as one set, as their Safe transactions create them on one day: the motions in flight, else new ones, then
///         one objection window, then each motion in order. A script is done, and left out, when its markets have no
///         records, when it pins motion ids none of which is in flight, or when it activates markets that are all on
///         the core. Once a set is enacted, a marker on the chain names it, and the same set enacts nothing there.
///         - `enactOnNode` enacts the set on an Anvil fork the script runs against, for CI.
///         - `enactInProcess` enacts it on the fork of a test, which first funds the Preseeder for `newActivations`.
contract PendingMotions is Script {
    using MarketParamsLib for MarketParams;

    /// @notice The account whose storage slot 0 holds the hash of the set last enacted on the chain.
    address public constant MARKER = address(uint160(uint256(keccak256("lido-lend.motions.pending-set"))));

    error UnsupportedChain(uint256 chainId);
    error OneArtifactExpected(string file);
    /// @notice Script `script` of the set pins motion `motionId` for its motion `index`, but the motion in flight for
    ///         it is `found`, while another of its pinned motions is in flight.
    error PendingScriptPinnedMotionDiffers(uint256 script, uint256 index, uint256 motionId, uint256 found);

    /// @notice The network of the chain in use, the folder of its motion scripts.
    function network() public view returns (string memory) {
        if (block.chainid == 1) return "mainnet";
        if (block.chainid == 560048) return "hoodi";
        revert UnsupportedChain(block.chainid);
    }

    /// @notice The pending scripts of the chain in use, in name order, from their `forge build` artifacts: nothing
    ///         imports them.
    function scripts() public returns (MotionBase[] memory list) {
        string memory folder = string.concat("script/motions/", network(), "/pending");
        if (!vm.exists(folder)) return list;
        Vm.DirEntry[] memory entries = vm.readDir(folder);
        string[] memory names = new string[](entries.length);
        uint256 n;
        for (uint256 i; i < entries.length; ++i) {
            string[] memory path = vm.split(entries[i].path, "/");
            string memory name = path[path.length - 1];
            if (!entries[i].isDir && vm.indexOf(name, ".s.sol") != type(uint256).max) names[n++] = name;
        }
        _sort(names, n);
        list = new MotionBase[](n);
        for (uint256 i; i < n; ++i) {
            Vm.DirEntry[] memory artifacts = vm.readDir(string.concat("out/", names[i]));
            if (artifacts.length != 1) revert OneArtifactExpected(names[i]);
            list[i] = MotionBase(vm.deployCode(artifacts[0].path));
            console2.log(string.concat("pending script ", vm.toString(i), ": ", names[i]));
        }
    }

    /// @notice The activations of the set that create markets: its activation motions not in flight, whose markets
    ///         the core lacks. Governance funds the preseeds of the motions in flight.
    function newActivations(MotionBase[] memory list) external returns (ActivationParams[] memory activations) {
        (bytes32 setHash, address[] memory factories, bytes[] memory calldatas, uint256[] memory ids) = _set(list);
        if (_holds(setHash)) return activations;
        address activation = RecordedProtocol.activateMarketFactory();
        ILidoLend core = ILidoLend(RecordedProtocol.current().core);
        activations = new ActivationParams[](factories.length);
        uint256 n;
        for (uint256 i; i < factories.length; ++i) {
            if (factories[i] != activation || ids[i] != 0) continue;
            ActivationParams memory a = abi.decode(calldatas[i], (ActivationParams));
            if (core.market(a.marketParams.id()).lastUpdate == 0) activations[n++] = a;
        }
        assembly ("memory-safe") {
            mstore(activations, n)
        }
    }

    /// @notice Enacts the set of `list` in process, unless the chain holds it. Returns the motions' ids.
    function enactInProcess(MotionBase[] memory list) public returns (uint256[] memory ids) {
        (bytes32 setHash, address[] memory factories, bytes[] memory calldatas, uint256[] memory found) = _set(list);
        if (_holds(setHash) || factories.length == 0) return ids;
        ids = EasyTrackMotions.enactInProcess(_easyTrack(), factories, calldatas, found);
        vm.store(MARKER, bytes32(0), setHash);
    }

    /// @notice Enacts the pending set on the Anvil node that the script runs against, unless the node holds it; see
    ///         {EasyTrackMotions.enactOnNode}. The Preseeder's balance is the node's.
    function enactOnNode() external returns (uint256[] memory ids) {
        (bytes32 setHash, address[] memory factories, bytes[] memory calldatas, uint256[] memory found) =
            _set(scripts());
        if (_holds(setHash) || factories.length == 0) return ids;
        ids = EasyTrackMotions.enactOnNode(_easyTrack(), factories, calldatas, found);
        vm.rpc("anvil_setStorageAt", string.concat('["', vm.toString(MARKER), '","0x0","', vm.toString(setHash), '"]'));
        vm.rpc("evm_mine", "[]");
        for (uint256 i; i < ids.length; ++i) {
            console2.log(string.concat("enacted motion ", vm.toString(ids[i])));
        }
    }

    /// @dev The motions of the scripts of `list` not done, in order, with their ids in flight, and the hash of every
    ///      script's motions, which names the set.
    function _set(MotionBase[] memory list)
        private
        returns (bytes32 setHash, address[] memory factories, bytes[] memory calldatas, uint256[] memory ids)
    {
        address[][] memory f = new address[][](list.length);
        bytes[][] memory c = new bytes[][](list.length);
        uint256[][] memory found = new uint256[][](list.length);
        bool[] memory done = new bool[](list.length);
        address activation = RecordedProtocol.activateMarketFactory();
        ILidoLend core = ILidoLend(RecordedProtocol.current().core);
        uint256 total;
        for (uint256 s; s < list.length; ++s) {
            (f[s], c[s], found[s]) = _motionsOf(list[s]);
            done[s] = f[s].length == 0 || _pinnedDone(s, list[s], found[s]) || _activated(f[s], c[s], activation, core);
            console2.log(
                string.concat("pending script ", vm.toString(s), done[s] ? ": done, left out" : ": in the set")
            );
            if (!done[s]) total += f[s].length;
        }
        setHash = keccak256(abi.encode(f, c));
        factories = new address[](total);
        calldatas = new bytes[](total);
        ids = new uint256[](total);
        uint256 k;
        for (uint256 s; s < list.length; ++s) {
            if (done[s]) continue;
            for (uint256 i; i < f[s].length; ++i) {
                (factories[k], calldatas[k], ids[k]) = (f[s][i], c[s][i], found[s][i]);
                ++k;
            }
        }
    }

    /// @dev The script's motions and their ids in flight; none for a script whose markets have no records.
    function _motionsOf(MotionBase script)
        private
        returns (address[] memory factories, bytes[] memory calldatas, uint256[] memory ids)
    {
        try script.getMotions() returns (address[] memory f, bytes[] memory c, uint256[] memory found) {
            return (f, c, found);
        } catch (bytes memory reason) {
            if (bytes4(reason) == DeployMarketBase.NothingToActivate.selector) return (factories, calldatas, ids);
            assembly ("memory-safe") {
                revert(add(reason, 32), mload(reason))
            }
        }
    }

    /// @dev Whether the script pins motion ids none of which is in flight: enacted, or objected. Pinned ids partly in
    ///      flight, or other than those in flight, fail the set.
    function _pinnedDone(uint256 s, MotionBase script, uint256[] memory found) private view returns (bool) {
        uint256[] memory pinned = script.motionIds();
        if (pinned.length == 0) return false;
        bool inFlight;
        for (uint256 i; i < found.length; ++i) {
            if (found[i] != 0) inFlight = true;
        }
        if (!inFlight) return true;
        for (uint256 i; i < found.length; ++i) {
            if (i >= pinned.length || found[i] != pinned[i]) {
                revert PendingScriptPinnedMotionDiffers(s, i, i < pinned.length ? pinned[i] : 0, found[i]);
            }
        }
        return false;
    }

    /// @dev Whether the motions activate markets, all of them on the core.
    function _activated(address[] memory factories, bytes[] memory calldatas, address activation, ILidoLend core)
        private
        view
        returns (bool)
    {
        uint256 activations;
        for (uint256 i; i < factories.length; ++i) {
            if (factories[i] != activation) continue;
            ++activations;
            if (core.market(abi.decode(calldatas[i], (ActivationParams)).marketParams.id()).lastUpdate == 0) {
                return false;
            }
        }
        return activations != 0;
    }

    function _holds(bytes32 setHash) private view returns (bool holds) {
        holds = vm.load(MARKER, bytes32(0)) == setHash;
        if (holds) console2.log("the chain holds this set of pending motions: nothing to enact");
    }

    function _easyTrack() private returns (IEasyTrack) {
        return IEasyTrack(IEVMScriptExecutor(RecordedProtocol.current().executor).easyTrack());
    }

    /// @dev Sorts the first `n` names in byte order, which is the date order of the scripts.
    function _sort(string[] memory names, uint256 n) private pure {
        for (uint256 i = 1; i < n; ++i) {
            string memory name = names[i];
            uint256 j = i;
            for (; j > 0 && _before(name, names[j - 1]); --j) {
                names[j] = names[j - 1];
            }
            names[j] = name;
        }
    }

    function _before(string memory a, string memory b) private pure returns (bool) {
        (bytes memory x, bytes memory y) = (bytes(a), bytes(b));
        for (uint256 k; k < x.length && k < y.length; ++k) {
            if (x[k] != y[k]) return x[k] < y[k];
        }
        return x.length < y.length;
    }
}
