// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {StdStyle, Test, Vm, console} from "forge-std/Test.sol";

/// @notice The expectation of a uint: a range, or any value.
struct Range {
    uint256 min;
    uint256 max;
    bool any;
}

/// @notice Any value, for one that use moves: read, so that its view counts as checked.
function moves() pure returns (Range memory) {
    return Range(0, type(uint256).max, true);
}

/// @notice Exactly `value`, where a matcher is expected: `[moves(), exactly(0)]`.
function exactly(uint256 value) pure returns (Range memory) {
    return Range(value, value, false);
}

/// @notice An address list: `list(a, b)`.
function list() pure returns (address[] memory l) {}

function list(address a) pure returns (address[] memory l) {
    l = new address[](1);
    l[0] = a;
}

function list(address a, address b) pure returns (address[] memory l) {
    l = new address[](2);
    (l[0], l[1]) = (a, b);
}

interface IOssifiableProxyViews {
    function proxy__getAdmin() external view returns (address);
    function proxy__getImplementation() external view returns (address);
    function proxy__getIsOssified() external view returns (bool);
}

interface IAccessControlViews {
    function getRoleAdmin(bytes32 role) external view returns (bytes32);
    function hasRole(bytes32 role, address account) external view returns (bool);
}

interface IAccessControlEnumerableViews {
    function getRoleAdmin(bytes32 role) external view returns (bytes32);
    function getRoleMember(bytes32 role, uint256 index) external view returns (address);
    function getRoleMemberCount(bytes32 role) external view returns (uint256);
    function getRoleMembers(bytes32 role) external view returns (address[] memory);
    function hasRole(bytes32 role, address account) external view returns (bool);
}

/// @notice The state of deployed contracts, one contract per test: `checks` opens it, each line maps one of its view
///         functions to an expectation, and the test fails, with every failed line, when a view function of its
///         artifact has neither a check nor a skip. Each check prints a line; `-vv` shows them.
///         The artifact is a contract of the build, `Name`, or for a contract built elsewhere an interface of the
///         spec that lists its views, `File.sol:Name`.
abstract contract StateSpec is Test {
    bytes32 private constant IMPLEMENTATION_SLOT = 0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc;
    bytes32 private constant ADMIN_SLOT = 0xb53127684a568b3173ae13b9f8a6016e243e63b6e8ee1178d6a717850b5d6103;
    bytes32 private constant ROLE_GRANTED = keccak256("RoleGranted(bytes32,address,address)");
    bytes32 private constant ROLE_REVOKED = keccak256("RoleRevoked(bytes32,address,address)");

    string private _path;
    address private _target;
    bool private _isProxy;
    /// @dev The view functions of the contract's artifact, by signature.
    string[] private _views;
    /// @dev The selectors a check or a skip has read.
    bytes4[] private _read;
    uint256 private _passed;
    uint256 private _failed;

    /// @notice The contract at `target`, named `path` in the report; `artifact` is its contract in `out/`.
    modifier checks(string memory path, string memory artifact, address target) {
        _open(path, artifact, target);
        _;
        _close(true);
    }

    /// @notice As `checks`, for some views only: those of an implementation behind a proxy the spec checks.
    modifier reads(string memory path, string memory artifact, address target) {
        _open(path, artifact, target);
        _;
        _close(false);
    }

    /// @notice `account`, with `name` beside it wherever the report prints it.
    function named(address account, string memory name) internal returns (address) {
        vm.label(account, name);
        return account;
    }

    // ---
    // PROXY AND ROLES
    // ---

    /// @notice The contract is an OssifiableProxy of `implementation` with `admin`, not ossified.
    function ossifiableProxy(address admin, address implementation) internal {
        _isProxy = true;
        _address("eip1967.implementation", _slotAddress(IMPLEMENTATION_SLOT), implementation);
        _address("eip1967.admin", _slotAddress(ADMIN_SLOT), admin);
        IOssifiableProxyViews proxy = IOssifiableProxyViews(_target);
        _address("proxy.proxy__getAdmin()", proxy.proxy__getAdmin(), admin);
        _address("proxy.proxy__getImplementation()", proxy.proxy__getImplementation(), implementation);
        bool ossified = proxy.proxy__getIsOssified();
        _check(!ossified, _at("proxy.proxy__getIsOssified()"), vm.toString(ossified), "false");
    }

    /// @notice A Safe proxy of `singleton`.
    function safeProxy(address singleton) internal {
        _isProxy = true;
        _address("implementation", _slotAddress(0), singleton);
    }

    /// @notice The storage slot `slot` holds `expected`.
    function slot(bytes32 slot_, bytes32 expected) internal {
        bytes32 actual = vm.load(_target, slot_);
        _check(
            actual == expected,
            _at(string.concat("storage.", vm.toString(slot_))),
            vm.toString(actual),
            vm.toString(expected)
        );
    }

    /// @notice The role's id is its name's hash (zero for the default admin), its admin the default admin role, and
    ///         its holders exactly `holders`, in any order. Covers the access-control views.
    function roles(function() external view returns (bytes32) role, address[] memory holders) internal {
        (string memory label, bytes32 id) = _role(role);
        IAccessControlEnumerableViews ac = IAccessControlEnumerableViews(_target);
        address[] memory held = ac.getRoleMembers(id);
        _check(_sameSet(held, holders), label, _list(held), _list(holders));
        _mark(ac.getRoleMember.selector);
        _mark(ac.getRoleMemberCount.selector);
        _mark(ac.getRoleMembers.selector);
    }

    /// @notice As `roles`, for access control without enumeration: the holders are the accounts whose last
    ///         RoleGranted or RoleRevoked event since `fromBlock` granted the role, each confirmed by `hasRole`.
    function grantedRoles(function() external view returns (bytes32) role, uint256 fromBlock, address[] memory holders)
        internal
    {
        (string memory label, bytes32 id) = _role(role);
        address[] memory held = _granted(id, fromBlock);
        bool ok = _sameSet(held, holders);
        for (uint256 i; i < held.length; ++i) {
            ok = ok && IAccessControlViews(_target).hasRole(id, held[i]);
        }
        _check(ok, label, _list(held), _list(holders));
    }

    function roles(function() external view returns (bytes32) role) internal {
        roles(role, list());
    }

    function roles(function() external view returns (bytes32) role, address a) internal {
        roles(role, list(a));
    }

    function roles(function() external view returns (bytes32) role, address a, address b) internal {
        roles(role, list(a, b));
    }

    function grantedRoles(function() external view returns (bytes32) role, uint256 fromBlock, address a) internal {
        grantedRoles(role, fromBlock, list(a));
    }

    /// @notice A view function the spec does not read, such as a constant of the code or a read of one account.
    function skip(bytes4 selector) internal {
        string memory signature = _mark(selector);
        if (vm.indexOf(signature, "(") == type(uint256).max) _fail(_at(signature), "not a view of the artifact");
        else _skipped(_at(vm.split(signature, "(")[0]));
    }

    /// @notice The run's header: the network and the fork's block.
    function header(string memory network) internal view {
        console.log(StdStyle.blue(string.concat("[state] ", network, " at block ", vm.toString(block.number))));
    }

    // ---
    // VALUES
    // ---

    function expect(function() external view returns (uint256) f, uint256 expected) internal {
        string memory label = _call(f.address, f.selector);
        uint256 actual = f();
        _check(actual == expected, label, vm.toString(actual), vm.toString(expected));
    }

    function expect(function() external view returns (uint256) f, Range memory expected) internal {
        _range(_call(f.address, f.selector), f(), expected);
    }

    function expect(function() external view returns (uint40) f, Range memory expected) internal {
        _range(_call(f.address, f.selector), f(), expected);
    }

    function expect(function() external view returns (uint104) f, Range memory expected) internal {
        _range(_call(f.address, f.selector), f(), expected);
    }

    function expect(function() external view returns (uint64) f, uint64 expected) internal {
        string memory label = _call(f.address, f.selector);
        uint64 actual = f();
        _check(actual == expected, label, vm.toString(actual), vm.toString(expected));
    }

    function expect(function() external view returns (uint40) f, uint40 expected) internal {
        string memory label = _call(f.address, f.selector);
        uint40 actual = f();
        _check(actual == expected, label, vm.toString(actual), vm.toString(expected));
    }

    function expect(function() external view returns (uint8) f, uint8 expected) internal {
        string memory label = _call(f.address, f.selector);
        uint8 actual = f();
        _check(actual == expected, label, vm.toString(actual), vm.toString(expected));
    }

    function expect(function() external view returns (int256) f, int256 expected) internal {
        string memory label = _call(f.address, f.selector);
        int256 actual = f();
        _check(actual == expected, label, vm.toString(actual), vm.toString(expected));
    }

    function expect(function() external view returns (bool) f, bool expected) internal {
        string memory label = _call(f.address, f.selector);
        bool actual = f();
        _check(actual == expected, label, vm.toString(actual), vm.toString(expected));
    }

    function expect(function() external view returns (bytes32) f, bytes32 expected) internal {
        string memory label = _call(f.address, f.selector);
        bytes32 actual = f();
        _check(actual == expected, label, vm.toString(actual), vm.toString(expected));
    }

    function expect(function() external view returns (address) f, address expected) internal {
        string memory label = _call(f.address, f.selector);
        address actual = f();
        _check(actual == expected, label, _name(actual), _name(expected));
    }

    function expect(function() external view returns (string memory) f, string memory expected) internal {
        string memory label = _call(f.address, f.selector);
        string memory actual = f();
        _check(keccak256(bytes(actual)) == keccak256(bytes(expected)), label, actual, expected);
    }

    function expect(
        function() external view returns (address[] memory, address[] memory) f,
        address[] memory first,
        address[] memory second
    ) internal {
        string memory label = _call(f.address, f.selector);
        (address[] memory a, address[] memory b) = f();
        bool ok = keccak256(abi.encode(a, b)) == keccak256(abi.encode(first, second));
        _check(
            ok,
            label,
            string.concat("[", _list(a), ", ", _list(b), "]"),
            string.concat("[", _list(first), ", ", _list(second), "]")
        );
    }

    function expect(function() external view returns (address[] memory) f, address[] memory expected) internal {
        string memory label = _call(f.address, f.selector);
        address[] memory actual = f();
        _check(keccak256(abi.encode(actual)) == keccak256(abi.encode(expected)), label, _list(actual), _list(expected));
    }

    function expect(
        function() external view returns (address[] memory, uint40[] memory) f,
        address[] memory first,
        uint40[] memory second
    ) internal {
        string memory label = _call(f.address, f.selector);
        (address[] memory a, uint40[] memory b) = f();
        bool ok = keccak256(abi.encode(a, b)) == keccak256(abi.encode(first, second));
        _check(
            ok,
            label,
            string.concat("[", _list(a), ", ", _uints(b), "]"),
            string.concat("[", _list(first), ", ", _uints(second), "]")
        );
    }

    function expect(function(address) external view returns (address) f, address key, address expected) internal {
        string memory label = _keyed(f.address, f.selector, _name(key));
        address actual = f(key);
        _check(actual == expected, label, _name(actual), _name(expected));
    }

    function expect(function(address) external view returns (uint40) f, address key, Range memory expected) internal {
        _range(_keyed(f.address, f.selector, _name(key)), f(key), expected);
    }

    function expect(function(address) external view returns (uint256) f, address key, uint256 expected) internal {
        string memory label = _keyed(f.address, f.selector, _name(key));
        uint256 actual = f(key);
        _check(actual == expected, label, vm.toString(actual), vm.toString(expected));
    }

    function expect(function(address) external view returns (uint256) f, address key, Range memory expected) internal {
        _range(_keyed(f.address, f.selector, _name(key)), f(key), expected);
    }

    function expect(function(address) external view returns (bool) f, address key, bool expected) internal {
        string memory label = _keyed(f.address, f.selector, _name(key));
        bool actual = f(key);
        _check(actual == expected, label, vm.toString(actual), vm.toString(expected));
    }

    /// @notice A flag that use moves: `moves()`.
    function expect(function(address) external view returns (bool) f, address key, Range memory expected) internal {
        _range(_keyed(f.address, f.selector, _name(key)), f(key) ? 1 : 0, expected);
    }

    function expect(function(address) external view returns (bytes memory) f, address key, bytes memory expected)
        internal
    {
        string memory label = _keyed(f.address, f.selector, _name(key));
        bytes memory actual = f(key);
        _check(keccak256(actual) == keccak256(expected), label, vm.toString(actual), vm.toString(expected));
    }

    function expect(function(bytes4) external view returns (bool) f, bytes4 key, bool expected) internal {
        string memory label = _keyed(f.address, f.selector, vm.toString(abi.encodePacked(key)));
        bool actual = f(key);
        _check(actual == expected, label, vm.toString(actual), vm.toString(expected));
    }

    /// @notice A page of a linked list read from `start`: its items and the next start.
    function expect(
        function(address, uint256) external view returns (address[] memory, address) f,
        address start,
        uint256 size,
        address[] memory items,
        address next
    ) internal {
        string memory label = _keyed(f.address, f.selector, string.concat(vm.toString(start), ",", vm.toString(size)));
        (address[] memory a, address b) = f(start, size);
        _check(
            keccak256(abi.encode(a, b)) == keccak256(abi.encode(items, next)),
            label,
            string.concat("[", _list(a), ", ", _name(b), "]"),
            string.concat("[", _list(items), ", ", _name(next), "]")
        );
    }

    function expect(function(uint256) external view returns (bool) f, uint256 key, bool expected) internal {
        string memory label = _keyed(f.address, f.selector, vm.toString(key));
        bool actual = f(key);
        _check(actual == expected, label, vm.toString(actual), vm.toString(expected));
    }

    // ---
    // INTERNAL HELPERS
    // ---

    /// @notice Marks a view of the spec's contract read and returns its line's label: `path.signature`.
    function _call(address target, bytes4 selector) internal returns (string memory) {
        require(target == _target, "StateSpec: the check reads another contract");
        return _at(_mark(selector));
    }

    /// @notice The label of a view read at one key: `path.name(key)`.
    function _keyed(address target, bytes4 selector, string memory key) internal returns (string memory) {
        require(target == _target, "StateSpec: the check reads another contract");
        return _at(string.concat(vm.split(_mark(selector), "(")[0], "(", key, ")"));
    }

    /// @notice An address check: both sides with their names.
    function _address(string memory label, address actual, address expected) internal {
        _check(actual == expected, _at(label), _name(actual), _name(expected));
    }

    /// @notice A line of the report; a failed one counts against the test.
    function _check(bool ok, string memory label, string memory actual, string memory expected) internal {
        if (ok) _pass(label, _value(actual));
        else _fail(label, string.concat(_value(actual), ", expected ", _value(expected)));
    }

    function _name(address account) internal view returns (string memory) {
        string memory label = vm.getLabel(account);
        string memory hex_ = StdStyle.cyan(vm.toString(account));
        if (bytes(label).length == 0 || vm.indexOf(label, "unlabeled:") == 0) return hex_;
        return string.concat(hex_, " (", label, ")");
    }

    // ---
    // RUN AND REPORT
    // ---

    function _open(string memory path, string memory artifact, address target) private {
        (_path, _target, _isProxy, _passed, _failed) = (path, target, false, 0, 0);
        delete _views;
        delete _read;
        string[] memory parts = vm.split(artifact, ":");
        string memory file = parts.length == 2 ? parts[0] : string.concat(artifact, ".sol");
        string memory name = parts.length == 2 ? parts[1] : artifact;
        string memory json = vm.readFile(string.concat("out/", file, "/", name, ".json"));
        string[] memory viewNames = new string[](256);
        uint256 count;
        for (uint256 i; vm.keyExistsJson(json, _abiKey(i, "")); ++i) {
            if (!vm.keyExistsJson(json, _abiKey(i, ".stateMutability"))) continue;
            string memory mutability = vm.parseJsonString(json, _abiKey(i, ".stateMutability"));
            if (!_eq(mutability, "view") && !_eq(mutability, "pure")) continue;
            if (!_eq(vm.parseJsonString(json, _abiKey(i, ".type")), "function")) continue;
            viewNames[count++] = vm.parseJsonString(json, _abiKey(i, ".name"));
        }
        string[] memory signatures = vm.parseJsonKeys(json, ".methodIdentifiers");
        for (uint256 i; i < signatures.length; ++i) {
            string memory function_ = vm.split(signatures[i], "(")[0];
            for (uint256 j; j < count; ++j) {
                if (_eq(viewNames[j], function_)) {
                    _views.push(signatures[i]);
                    break;
                }
            }
        }
    }

    function _close(bool whole) private {
        for (uint256 i; whole && i < _views.length; ++i) {
            bytes4 selector = bytes4(keccak256(bytes(_views[i])));
            bool read;
            for (uint256 j; j < _read.length && !read; ++j) {
                read = _read[j] == selector;
            }
            if (!read) _fail(_at(_views[i]), "no check and no skip");
        }
        if (whole && !_isProxy) _address("eip1967.implementation", _slotAddress(IMPLEMENTATION_SLOT), address(0));
        string memory failed = string.concat(vm.toString(_failed), " failed");
        console.log(
            string.concat(
                StdStyle.magenta(_path),
                ": ",
                StdStyle.green(string.concat(vm.toString(_passed), " passed")),
                ", ",
                _failed == 0 ? failed : StdStyle.red(failed)
            )
        );
        if (_failed != 0) fail();
    }

    /// @notice Checks a role's id and admin and returns its label and id.
    function _role(function() external view returns (bytes32) role) private returns (string memory label, bytes32 id) {
        string memory name = vm.replace(_mark(role.selector), "()", "");
        label = _at(string.concat("roles.", name));
        id = role();
        bytes32 expectedId =
            keccak256(bytes(name)) == keccak256("DEFAULT_ADMIN_ROLE") ? bytes32(0) : keccak256(bytes(name));
        _check(id == expectedId, string.concat(label, ".id"), vm.toString(id), vm.toString(expectedId));
        bytes32 admin = IAccessControlViews(_target).getRoleAdmin(id);
        _check(admin == 0, string.concat(label, ".admin"), vm.toString(admin), vm.toString(bytes32(0)));
        _mark(IAccessControlViews.getRoleAdmin.selector);
        _mark(IAccessControlViews.hasRole.selector);
    }

    /// @notice The accounts whose last RoleGranted or RoleRevoked event for `id` since `fromBlock` granted it.
    function _granted(bytes32 id, uint256 fromBlock) private returns (address[] memory held) {
        bytes32[] memory topics = new bytes32[](2);
        (topics[0], topics[1]) = (ROLE_GRANTED, id);
        Vm.EthGetLogs[] memory grants = vm.eth_getLogs(fromBlock, block.number, _target, topics);
        topics[0] = ROLE_REVOKED;
        Vm.EthGetLogs[] memory revokes = vm.eth_getLogs(fromBlock, block.number, _target, topics);
        held = new address[](grants.length);
        uint256 count;
        for (uint256 i; i < grants.length; ++i) {
            address account = address(uint160(uint256(grants[i].topics[2])));
            if (_after(revokes, account, grants[i]) || _after(grants, account, grants[i])) continue;
            held[count++] = account;
        }
        assembly ("memory-safe") {
            mstore(held, count)
        }
    }

    /// @notice Whether `logs` hold an event for `account` later than `log`.
    function _after(Vm.EthGetLogs[] memory logs, address account, Vm.EthGetLogs memory log)
        private
        pure
        returns (bool)
    {
        for (uint256 i; i < logs.length; ++i) {
            if (address(uint160(uint256(logs[i].topics[2]))) != account) continue;
            if (logs[i].blockNumber > log.blockNumber) return true;
            if (logs[i].blockNumber == log.blockNumber && logs[i].logIndex > log.logIndex) return true;
        }
        return false;
    }

    /// @notice Marks `selector` read and returns its signature from the artifact.
    function _mark(bytes4 selector) private returns (string memory) {
        _read.push(selector);
        for (uint256 i; i < _views.length; ++i) {
            if (bytes4(keccak256(bytes(_views[i]))) == selector) return _views[i];
        }
        return vm.toString(abi.encodePacked(selector));
    }

    function _range(string memory label, uint256 actual, Range memory expected) internal {
        _check(_in(actual, expected), label, _shown(actual, expected), _described(expected));
    }

    function _in(uint256 actual, Range memory expected) internal pure returns (bool) {
        return expected.any || (actual >= expected.min && actual <= expected.max);
    }

    /// @notice The value as a passed line prints it: what a matcher accepts loosely is printed by its rule, so that
    ///         two runs of one deployment print the same line.
    function _shown(uint256 actual, Range memory expected) internal pure returns (string memory) {
        return expected.any ? "any value" : vm.toString(actual);
    }

    function _described(Range memory expected) internal pure returns (string memory) {
        if (expected.any) return "any value";
        if (expected.min == expected.max) return vm.toString(expected.min);
        if (expected.max == type(uint256).max) return string.concat(">= ", vm.toString(expected.min));
        return string.concat("in [", vm.toString(expected.min), ", ", vm.toString(expected.max), "]");
    }

    function _pass(string memory label, string memory text) private {
        ++_passed;
        _print(StdStyle.green(unicode"✔"), label, text);
    }

    function _fail(string memory label, string memory text) private {
        ++_failed;
        _print(StdStyle.red(unicode"✘"), label, text);
    }

    /// @notice A skipped view: counted as passed, marked as State Mate marks it.
    function _skipped(string memory label) private {
        ++_passed;
        _print(StdStyle.yellow(unicode"⚠"), label, StdStyle.yellow("skipped"));
    }

    /// @notice Prints a report line after its colored mark; forge drops the colors off a terminal and under NO_COLOR.
    function _print(string memory mark, string memory label, string memory text) private pure {
        console.log(string.concat(mark, " ", label, ": ", text));
    }

    /// @notice A value in yellow; an address inside keeps its own color, and the yellow resumes after it.
    function _value(string memory text) private pure returns (string memory) {
        return StdStyle.yellow(vm.replace(text, StdStyle.RESET, string.concat(StdStyle.RESET, StdStyle.YELLOW)));
    }

    function _at(string memory label) private view returns (string memory) {
        return string.concat(StdStyle.magenta(_path), ".", label);
    }

    function _slotAddress(bytes32 slot_) private view returns (address) {
        return address(uint160(uint256(vm.load(_target, slot_))));
    }

    function _list(address[] memory accounts) internal view returns (string memory s) {
        s = "[";
        for (uint256 i; i < accounts.length; ++i) {
            s = string.concat(s, i == 0 ? "" : ", ", _name(accounts[i]));
        }
        s = string.concat(s, "]");
    }

    function _uints(uint40[] memory values) private pure returns (string memory s) {
        s = "[";
        for (uint256 i; i < values.length; ++i) {
            s = string.concat(s, i == 0 ? "" : ", ", vm.toString(values[i]));
        }
        s = string.concat(s, "]");
    }

    function _sameSet(address[] memory a, address[] memory b) private pure returns (bool) {
        if (a.length != b.length) return false;
        for (uint256 i; i < a.length; ++i) {
            bool found;
            for (uint256 j; j < b.length && !found; ++j) {
                found = a[i] == b[j];
            }
            if (!found) return false;
        }
        return true;
    }

    function _abiKey(uint256 i, string memory field) private view returns (string memory) {
        return string.concat(".abi[", vm.toString(i), "]", field);
    }

    function _eq(string memory a, string memory b) private pure returns (bool) {
        return keccak256(bytes(a)) == keccak256(bytes(b));
    }
}
