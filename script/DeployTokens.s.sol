// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Script.sol";
import "../src/MockERC20.sol";

contract DeployTokensScript is Script {
    function run() external {
        vm.startBroadcast();
        
        MockERC20 mockWBTC = new MockERC20("Mock Wrapped Bitcoin", "mockWBTC", 8);
        MockERC20 mockLstBTC = new MockERC20("Mock Liquid Staked BTC", "mockLstBTC", 18);
        
        console.log("Mock wBTC Token:", address(mockWBTC));
        console.log("Mock lstBTC Token:", address(mockLstBTC));
        
        vm.stopBroadcast();
    }
}