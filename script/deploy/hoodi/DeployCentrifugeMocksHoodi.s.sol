// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.36;

import {Script, console2} from "forge-std/Script.sol";
import {CentrifugeMocks} from "./CentrifugeMocks.sol";

/// @notice Deploys the Hoodi Centrifuge mocks, their implementations and proxies, at their CREATE2 addresses inside a
///         broadcast; one already deployed is left as it is. Run it before the Hoodi Centrifuge markets' scripts.
contract DeployCentrifugeMocksHoodi is Script {
    function run() external {
        require(block.chainid == 560048, "DeployCentrifugeMocksHoodi: Hoodi only");
        vm.startBroadcast();
        CentrifugeMocks.deployMissing();
        vm.stopBroadcast();
        console2.log("member list:", CentrifugeMocks.memberList());
        console2.log("JTRSY:", CentrifugeMocks.jtrsy());
        console2.log("JAAA:", CentrifugeMocks.jaaa());
        console2.log("deJTRSY:", CentrifugeMocks.dejtrsy());
        console2.log("deJAAA:", CentrifugeMocks.dejaaa());
        console2.log("JTRSY vault:", CentrifugeMocks.jtrsyVault());
        console2.log("JAAA vault:", CentrifugeMocks.jaaaVault());
        console2.log("deJTRSY vault:", CentrifugeMocks.dejtrsyVault());
        console2.log("deJAAA vault:", CentrifugeMocks.dejaaaVault());
        console2.log("JTRSY feed:", CentrifugeMocks.jtrsyFeed());
        console2.log("JAAA feed:", CentrifugeMocks.jaaaFeed());
        console2.log("deJTRSY feed:", CentrifugeMocks.dejtrsyFeed());
        console2.log("deJAAA feed:", CentrifugeMocks.dejaaaFeed());
        console2.log("member list implementation:", CentrifugeMocks.memberListImplementation());
        console2.log("share token implementation:", CentrifugeMocks.shareTokenImplementation());
        console2.log("vault implementation:", CentrifugeMocks.vaultImplementation());
        console2.log("feed implementation:", CentrifugeMocks.feedImplementation());
    }
}
