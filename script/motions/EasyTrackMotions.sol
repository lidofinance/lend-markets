// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {Vm} from "forge-std/Vm.sol";

/// @dev Easy Track: a factory's trusted caller creates a motion, and anyone enacts it once its duration has passed
///      without objection.
interface IEasyTrack {
    /// @dev Easy Track's record of a motion in flight.
    struct MotionRecord {
        uint256 id;
        address evmScriptFactory;
        address creator;
        uint256 duration;
        uint256 startDate;
        uint256 snapshotBlock;
        uint256 objectionsThreshold;
        uint256 objectionsAmount;
        bytes32 evmScriptHash;
    }

    function motionDuration() external view returns (uint256);
    function getMotions() external view returns (MotionRecord[] memory);
    function getMotion(uint256 motionId) external view returns (MotionRecord memory);
    function isEVMScriptFactory(address factory) external view returns (bool);
    function createMotion(address factory, bytes calldata motionCalldata) external returns (uint256);
    function enactMotion(uint256 motionId, bytes calldata motionCalldata) external;
}

/// @dev An Easy Track factory: it builds a motion's EVMScript from its calldata.
interface IEVMScriptFactory {
    function trustedCaller() external view returns (address);
    function createEVMScript(address creator, bytes memory motionCalldata) external view returns (bytes memory);
}

/// @dev The Easy Track EVMScriptExecutor: it runs an EVMScript that Easy Track sends.
interface IEVMScriptExecutor {
    function easyTrack() external view returns (address);
    function executeEVMScript(bytes memory evmScript) external returns (bytes memory);
}

/// @dev The Safe of a factory's trusted caller.
interface IMotionSafe {
    function nonce() external view returns (uint256);
    function domainSeparator() external view returns (bytes32);
    function getTransactionHash(
        address to,
        uint256 value,
        bytes calldata data,
        uint8 operation,
        uint256 safeTxGas,
        uint256 baseGas,
        uint256 gasPrice,
        address gasToken,
        address refundReceiver,
        uint256 nonce
    ) external view returns (bytes32);
}

/// @notice One Easy Track motion: its factory, its calldata and its subject, what it acts on, which tells another
///         motion for the same thing.
struct Motion {
    address factory;
    bytes motionCalldata;
    function(bytes memory) pure returns (bytes32) subjectOf;
}

/// @notice The Safe transaction that creates a set of motions from their trusted caller: a call to Easy Track for one
///         motion, a delegate call to MultiSendCallOnly for several.
struct MotionSafeTransaction {
    address safe;
    address to;
    bytes data;
    uint8 operation;
}

/// @notice A motion's life on Easy Track: the trusted caller's Safe transaction that creates a set of motions, the
///         motions of the set in flight, and their creation and enactment, in process with cheatcodes or on an Anvil
///         node over its RPC. The motions of a Safe transaction share their trusted caller. A set's motions are
///         created together, each by its factory's trusted caller, wait out one objection window and are enacted in
///         order.
library EasyTrackMotions {
    Vm private constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    /// @notice MultiSendCallOnly 1.4.1, through which Safe{Wallet}'s Transaction Builder sends a batch of a Safe 1.4.1.
    address internal constant MULTI_SEND_CALL_ONLY = 0x9641d764fc13c8B624c04430C7356C1C7C8102e2;
    /// @dev The EIP-712 type hash of a Safe transaction.
    bytes32 internal constant SAFE_TX_TYPEHASH = 0xbb8310d486368db6bd6f849402fdd73ad53d316b5a4b2644ad6efe0f941286d8;
    bytes32 internal constant MOTION_CREATED = keccak256("MotionCreated(uint256,address,address,bytes,bytes)");
    /// @notice The account that enacts the motions on a node.
    address internal constant ENACTOR = address(uint160(uint256(keccak256("lido-lend.motions.enactor"))));
    /// @dev 30 000 000 gas for each transaction sent to a node, and 100 ether for each sender, as RPC quantities.
    string private constant NODE_GAS = "0x1c9c380";
    string private constant NODE_BALANCE = "0x56bc75e2d63100000";

    /// @notice Motion `motionId` in flight acts on the same subject as a motion of the set, with other calldata.
    error MotionInFlightWithOtherParams(uint256 motionId);
    error NoMotionCreatedLog(uint256 motionId);
    error MixedTrustedCallers(address first, address other);
    error MotionNotCreated(uint256 index);
    error MotionNotEnacted(uint256 motionId);
    /// @notice The safeTxHash computed here differs from the Safe's own `getTransactionHash`.
    error SafeTxHashDiffers(bytes32 computed, bytes32 safes);

    /// @notice The trusted caller that every motion of a Safe transaction shares.
    function trustedCaller(Motion[] memory motions) internal view returns (address caller) {
        caller = IEVMScriptFactory(motions[0].factory).trustedCaller();
        for (uint256 i = 1; i < motions.length; ++i) {
            address other = IEVMScriptFactory(motions[i].factory).trustedCaller();
            if (other != caller) revert MixedTrustedCallers(caller, other);
        }
    }

    /// @notice The trusted caller's Safe transaction that creates every motion of the set, in order.
    function safeTransaction(IEasyTrack easyTrack, Motion[] memory motions)
        internal
        view
        returns (MotionSafeTransaction memory t)
    {
        t.safe = trustedCaller(motions);
        if (motions.length == 1) {
            t.to = address(easyTrack);
            t.data = createCall(motions[0]);
            return t;
        }
        bytes memory packed;
        for (uint256 i; i < motions.length; ++i) {
            bytes memory call = createCall(motions[i]);
            packed = bytes.concat(packed, abi.encodePacked(uint8(0), address(easyTrack), uint256(0), call.length, call));
        }
        t.to = MULTI_SEND_CALL_ONLY;
        t.data = abi.encodeWithSignature("multiSend(bytes)", packed);
        t.operation = 1;
    }

    /// @notice The EIP-712 domain hash, message hash and safeTxHash of `t` at `nonce`, with no gas refund; the
    ///         safeTxHash is checked against the Safe's own.
    function safeHashes(MotionSafeTransaction memory t, uint256 nonce)
        internal
        view
        returns (bytes32 domainHash, bytes32 messageHash, bytes32 safeTxHash)
    {
        domainHash = IMotionSafe(t.safe).domainSeparator();
        messageHash = keccak256(
            abi.encode(
                SAFE_TX_TYPEHASH,
                t.to,
                uint256(0),
                keccak256(t.data),
                t.operation,
                uint256(0),
                uint256(0),
                uint256(0),
                address(0),
                address(0),
                nonce
            )
        );
        safeTxHash = keccak256(abi.encodePacked(bytes1(0x19), bytes1(0x01), domainHash, messageHash));
        bytes32 safes = IMotionSafe(t.safe)
            .getTransactionHash(t.to, 0, t.data, t.operation, 0, 0, 0, address(0), address(0), nonce);
        if (safeTxHash != safes) revert SafeTxHashDiffers(safeTxHash, safes);
    }

    /// @notice A motion of a factory whose calldata is `abi.encode(action, payload)`, as five Lido Lend factories take
    /// it.
    function actionMotion(
        address factory,
        uint8 action,
        bytes memory payload,
        function(bytes memory) pure returns (bytes32) subjectOf
    ) internal pure returns (Motion memory) {
        return Motion({factory: factory, motionCalldata: abi.encode(action, payload), subjectOf: subjectOf});
    }

    /// @notice The action and the payload of such a motion's calldata.
    function decodeAction(bytes memory motionCalldata) internal pure returns (uint8 action, bytes memory payload) {
        return abi.decode(motionCalldata, (uint8, bytes));
    }

    /// @notice Easy Track's `createMotion` call of `m`.
    function createCall(Motion memory m) internal pure returns (bytes memory) {
        return abi.encodeCall(IEasyTrack.createMotion, (m.factory, m.motionCalldata));
    }

    /// @notice For each motion of the set, the motion in flight with its calldata, or zero.
    function inFlight(IEasyTrack easyTrack, Motion[] memory motions) internal returns (uint256[] memory ids) {
        IEasyTrack.MotionRecord[] memory onChain = easyTrack.getMotions();
        uint256[] memory onChainIds = new uint256[](onChain.length);
        address[] memory factories = new address[](onChain.length);
        bytes[] memory calldatas = new bytes[](onChain.length);
        for (uint256 i; i < onChain.length; ++i) {
            onChainIds[i] = onChain[i].id;
            factories[i] = onChain[i].evmScriptFactory;
            if (_hasFactory(motions, factories[i])) calldatas[i] = _loggedCalldata(easyTrack, onChain[i]);
        }
        ids = new uint256[](motions.length);
        for (uint256 j; j < motions.length; ++j) {
            ids[j] = motionOf(onChainIds, factories, calldatas, motions[j]);
        }
    }

    /// @notice Of the motions `ids`, of the factories `factories` and with the calldata `calldatas`, the first that is
    ///         `m`, or zero. Any of `m`'s factory and subject with other calldata fails the run: enacting `m` instead
    ///         would test a state that the motion in flight does not make.
    function motionOf(uint256[] memory ids, address[] memory factories, bytes[] memory calldatas, Motion memory m)
        internal
        pure
        returns (uint256 motionId)
    {
        bytes32 subject = m.subjectOf(m.motionCalldata);
        bytes32 motionHash = keccak256(m.motionCalldata);
        for (uint256 i; i < ids.length; ++i) {
            if (ids[i] == 0 || factories[i] != m.factory) continue;
            if (m.subjectOf(calldatas[i]) != subject) continue;
            if (keccak256(calldatas[i]) != motionHash) revert MotionInFlightWithOtherParams(ids[i]);
            if (motionId == 0) motionId = ids[i];
        }
    }

    /// @notice Enacts the set in process: the motions in flight with its calldata, else new ones from their factories'
    ///         trusted callers, then the objection window, then each motion in order.
    function enactInProcess(IEasyTrack easyTrack, Motion[] memory motions) internal returns (uint256[] memory ids) {
        return enactInProcess(easyTrack, motions, inFlight(easyTrack, motions));
    }

    /// @notice {enactInProcess} with `ids`, the motions in flight from {inFlight}, already looked up.
    function enactInProcess(IEasyTrack easyTrack, Motion[] memory motions, uint256[] memory ids)
        internal
        returns (uint256[] memory)
    {
        (address[] memory factories, bytes[] memory calldatas) = _split(motions);
        return enactInProcess(easyTrack, factories, calldatas, ids);
    }

    /// @notice {enactInProcess} of the motions of `factories` with `calldatas`, and `ids` from {inFlight}.
    function enactInProcess(
        IEasyTrack easyTrack,
        address[] memory factories,
        bytes[] memory calldatas,
        uint256[] memory ids
    ) internal returns (uint256[] memory) {
        uint256 end;
        for (uint256 i; i < factories.length; ++i) {
            if (ids[i] == 0) {
                vm.prank(IEVMScriptFactory(factories[i]).trustedCaller());
                ids[i] = easyTrack.createMotion(factories[i], calldatas[i]);
            }
            IEasyTrack.MotionRecord memory motion = easyTrack.getMotion(ids[i]);
            if (motion.startDate + motion.duration > end) end = motion.startDate + motion.duration;
        }
        if (block.timestamp <= end) vm.warp(end + 1);
        for (uint256 i; i < factories.length; ++i) {
            easyTrack.enactMotion(ids[i], calldatas[i]);
        }
        return ids;
    }

    /// @notice Enacts the set on the Anvil node that the script runs against, by its RPC: the same sequence as
    ///         {enactInProcess}. Its first calls are Anvil's own (`anvil_setAutomine`), so any other node refuses it
    ///         before a transaction is sent. The script's fork keeps the node's state at its start, so each read after
    /// a send goes to the node.
    function enactOnNode(IEasyTrack easyTrack, Motion[] memory motions) internal returns (uint256[] memory ids) {
        return enactOnNode(easyTrack, motions, inFlight(easyTrack, motions));
    }

    /// @notice {enactOnNode} with `ids`, the motions in flight from {inFlight}, already looked up.
    function enactOnNode(IEasyTrack easyTrack, Motion[] memory motions, uint256[] memory ids)
        internal
        returns (uint256[] memory)
    {
        (address[] memory factories, bytes[] memory calldatas) = _split(motions);
        return enactOnNode(easyTrack, factories, calldatas, ids);
    }

    /// @notice {enactOnNode} of the motions of `factories` with `calldatas`, and `ids` from {inFlight}.
    function enactOnNode(
        IEasyTrack easyTrack,
        address[] memory factories,
        bytes[] memory calldatas,
        uint256[] memory ids
    ) internal returns (uint256[] memory) {
        // Anvil answers a send before it mines it; each send is mined by hand, so the next read sees it.
        _rpc("anvil_setAutomine", "[false]");
        _fundOnNode(ENACTOR);
        uint256[] memory before = _motionIdsOnNode(easyTrack);
        uint256 creating;
        for (uint256 i; i < factories.length; ++i) {
            if (ids[i] != 0) continue;
            address caller = IEVMScriptFactory(factories[i]).trustedCaller();
            _fundOnNode(caller);
            _sendOnNode(
                caller, address(easyTrack), abi.encodeCall(IEasyTrack.createMotion, (factories[i], calldatas[i]))
            );
            ++creating;
        }
        if (creating != 0) assignCreated(ids, before, _motionIdsOnNode(easyTrack));
        _passObjectionWindowOnNode(easyTrack, ids);
        for (uint256 i; i < factories.length; ++i) {
            _sendOnNode(ENACTOR, address(easyTrack), abi.encodeCall(IEasyTrack.enactMotion, (ids[i], calldatas[i])));
        }
        uint256[] memory remaining = _motionIdsOnNode(easyTrack);
        for (uint256 i; i < ids.length; ++i) {
            for (uint256 k; k < remaining.length; ++k) {
                if (remaining[k] == ids[i]) revert MotionNotEnacted(ids[i]);
            }
        }
        _rpc("anvil_setAutomine", "[true]");
        return ids;
    }

    /// @notice Gives the motions in `afterward` that are not in `before`, in their order, to the slots of `ids` that
    ///         hold zero, in order; a slot left at zero fails the run.
    function assignCreated(uint256[] memory ids, uint256[] memory before, uint256[] memory afterward) internal pure {
        uint256 next;
        for (uint256 k; k < afterward.length; ++k) {
            bool existed;
            for (uint256 b; b < before.length && !existed; ++b) {
                existed = before[b] == afterward[k];
            }
            if (existed) continue;
            while (next < ids.length && ids[next] != 0) ++next;
            if (next == ids.length) break;
            ids[next] = afterward[k];
        }
        for (uint256 i; i < ids.length; ++i) {
            if (ids[i] == 0) revert MotionNotCreated(i);
        }
    }

    function _split(Motion[] memory motions)
        private
        pure
        returns (address[] memory factories, bytes[] memory calldatas)
    {
        factories = new address[](motions.length);
        calldatas = new bytes[](motions.length);
        for (uint256 i; i < motions.length; ++i) {
            (factories[i], calldatas[i]) = (motions[i].factory, motions[i].motionCalldata);
        }
    }

    function _hasFactory(Motion[] memory motions, address factory) private pure returns (bool) {
        for (uint256 i; i < motions.length; ++i) {
            if (motions[i].factory == factory) return true;
        }
        return false;
    }

    /// @dev The calldata of `motion`, from its `MotionCreated` log at its `snapshotBlock`, the block that created it.
    function _loggedCalldata(IEasyTrack easyTrack, IEasyTrack.MotionRecord memory motion)
        private
        returns (bytes memory motionCalldata)
    {
        bytes32[] memory topics = new bytes32[](2);
        topics[0] = MOTION_CREATED;
        topics[1] = bytes32(motion.id);
        Vm.EthGetLogs[] memory logs =
            vm.eth_getLogs(motion.snapshotBlock, motion.snapshotBlock, address(easyTrack), topics);
        if (logs.length != 1) revert NoMotionCreatedLog(motion.id);
        (, motionCalldata,) = abi.decode(logs[0].data, (address, bytes, bytes));
    }

    /// @dev Moves the node's time past the latest end of the motions `ids`, as {enactInProcess} warps, only when the
    ///      node's latest block is not past it. That block is no earlier than the script's start, nor than the start
    ///      of a motion the script created on the node.
    function _passObjectionWindowOnNode(IEasyTrack easyTrack, uint256[] memory ids) private {
        IEasyTrack.MotionRecord[] memory motions = _motionsOnNode(easyTrack);
        uint256 end;
        uint256 latest = block.timestamp;
        for (uint256 k; k < motions.length; ++k) {
            for (uint256 i; i < ids.length; ++i) {
                if (motions[k].id != ids[i]) continue;
                if (motions[k].startDate + motions[k].duration > end) end = motions[k].startDate + motions[k].duration;
                if (motions[k].startDate > latest) latest = motions[k].startDate;
            }
        }
        if (latest > end) return;
        _rpc("evm_increaseTime", string.concat("[", vm.toString(end + 1 - latest), "]"));
        _rpc("evm_mine", "[]");
    }

    function _motionIdsOnNode(IEasyTrack easyTrack) private returns (uint256[] memory ids) {
        IEasyTrack.MotionRecord[] memory motions = _motionsOnNode(easyTrack);
        ids = new uint256[](motions.length);
        for (uint256 i; i < motions.length; ++i) {
            ids[i] = motions[i].id;
        }
    }

    function _motionsOnNode(IEasyTrack easyTrack) private returns (IEasyTrack.MotionRecord[] memory) {
        bytes memory result = _rpc(
            "eth_call",
            string.concat(
                '[{"to":"',
                vm.toString(address(easyTrack)),
                '","data":"',
                vm.toString(abi.encodeCall(IEasyTrack.getMotions, ())),
                '"},"latest"]'
            )
        );
        return abi.decode(result, (IEasyTrack.MotionRecord[]));
    }

    function _fundOnNode(address account) private {
        _rpc("anvil_impersonateAccount", string.concat('["', vm.toString(account), '"]'));
        _rpc("anvil_setBalance", string.concat('["', vm.toString(account), '","', NODE_BALANCE, '"]'));
    }

    function _sendOnNode(address from, address to, bytes memory data) private {
        _rpc(
            "eth_sendTransaction",
            string.concat(
                '[{"from":"',
                vm.toString(from),
                '","to":"',
                vm.toString(to),
                '","data":"',
                vm.toString(data),
                '","gas":"',
                NODE_GAS,
                '"}]'
            )
        );
        _rpc("evm_mine", "[]");
    }

    function _rpc(string memory method, string memory params) private returns (bytes memory) {
        return vm.rpc(method, params);
    }
}
