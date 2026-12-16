// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {Vm} from "forge-std/Vm.sol";
import {LidoLendVaultAdapter} from "../../src/adapters/LidoLendVaultAdapter.sol";
import {ProtocolAddresses} from "./ProtocolDeployer.sol";

/// @dev The tokens the general adapter wraps: WETH, and wstETH, whose `stETH()` is the adapter's stETH.
struct BundlerParameters {
    address weth;
    address wstEth;
}

struct BundlerAddresses {
    address bundler;
    address generalAdapter;
    address vaultAdapter;
}

/// @notice Deploys the bundler and its adapters over a protocol.
library BundlerDeployer {
    Vm private constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    /// @notice Deploys Bundler3 and its adapters over `p`'s core, from the artifacts `forge build` writes for them.
    function deployBundler(ProtocolAddresses memory p, BundlerParameters memory parameters)
        internal
        returns (BundlerAddresses memory d)
    {
        require(block.chainid == p.chainId, "Wrong bundler chain");
        require(p.core.code.length != 0, "Missing bundler protocol");
        require(parameters.weth.code.length != 0 && parameters.wstEth.code.length != 0, "Missing bundler token");
        // The upstream dependencies pin a different compiler from the lending contracts.
        d.bundler = vm.deployCode("Bundler3.sol:Bundler3");
        d.generalAdapter = vm.deployCode(
            "EthereumGeneralAdapter1.sol:EthereumGeneralAdapter1",
            abi.encode(d.bundler, p.core, parameters.weth, parameters.wstEth)
        );
        d.vaultAdapter = address(new LidoLendVaultAdapter(d.bundler));
    }
}
