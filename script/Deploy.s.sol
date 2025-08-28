// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Script.sol";
import "../src/BTCVault.sol";
import "../src/CustodianAdapter.sol";
import "../src/LstBTCStrategy.sol";
import "../src/SimpleOracle.sol";
import "../src/MockERC20.sol";
import "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";

contract DeployScript is Script {
    function run() external {
        vm.startBroadcast();
        
        // Deploy mock tokens first
        MockERC20 mockWBTC = new MockERC20("Mock Wrapped Bitcoin", "mockWBTC", 8);
        MockERC20 mockLstBTC = new MockERC20("Mock Liquid Staked BTC", "mockLstBTC", 18);
        
        console.log("Mock wBTC Token:", address(mockWBTC));
        console.log("Mock lstBTC Token:", address(mockLstBTC));
        
        // Deploy implementations
        BTCVault vaultImpl = new BTCVault();
        CustodianAdapter custodianImpl = new CustodianAdapter();
        LstBTCStrategy strategyImpl = new LstBTCStrategy();
        SimpleOracle oracleImpl = new SimpleOracle();
        
        // Deploy proxies with initialization
        bytes memory oracleInitData = abi.encodeWithSelector(
            SimpleOracle.initialize.selector
        );
        ERC1967Proxy oracleProxy = new ERC1967Proxy(
            address(oracleImpl),
            oracleInitData
        );
        SimpleOracle oracle = SimpleOracle(address(oracleProxy));
        
        bytes memory custodianInitData = abi.encodeWithSelector(
            CustodianAdapter.initialize.selector,
            address(mockLstBTC),
            address(oracle),
            300, // 5 minutes cooldown
            1000000 ether // 1M daily volume limit
        );
        ERC1967Proxy custodianProxy = new ERC1967Proxy(
            address(custodianImpl),
            custodianInitData
        );
        CustodianAdapter custodian = CustodianAdapter(address(custodianProxy));
        
        bytes memory strategyInitData = abi.encodeWithSelector(
            LstBTCStrategy.initialize.selector,
            address(mockLstBTC),
            address(0), // No yield source for MVP
            500, // 5% performance fee
            msg.sender // Fee recipient
        );
        ERC1967Proxy strategyProxy = new ERC1967Proxy(
            address(strategyImpl),
            strategyInitData
        );
        LstBTCStrategy strategy = LstBTCStrategy(address(strategyProxy));
        
        // Prepare supported tokens array
        address[] memory supportedTokens = new address[](2);
        supportedTokens[0] = address(mockWBTC);
        supportedTokens[1] = address(mockLstBTC);
        
        bytes memory vaultInitData = abi.encodeWithSelector(
            BTCVault.initialize.selector,
            address(strategy),
            address(custodian),
            supportedTokens,
            1000000 ether // Max supply: 1M tokens
        );
        ERC1967Proxy vaultProxy = new ERC1967Proxy(
            address(vaultImpl),
            vaultInitData
        );
        BTCVault vault = BTCVault(address(vaultProxy));
        
        // Set initial prices (wBTC ~$116k, lstBTC ~$116k)
        oracle.updatePrice(address(mockWBTC), 116000 * 1e18);
        oracle.updatePrice(address(mockLstBTC), 116000 * 1e18);
        
        console.log("");
        console.log("=== DEPLOYED CONTRACTS ===");
        console.log("BTCVault Proxy:", address(vault));
        console.log("CustodianAdapter Proxy:", address(custodian));
        console.log("LstBTCStrategy Proxy:", address(strategy));
        console.log("SimpleOracle Proxy:", address(oracle));
        console.log("");
        console.log("=== FRONTEND INTEGRATION ===");
        console.log("Update wagmi.ts with these addresses:");
        console.log("VAULT_ADDRESS:", address(vault));
        console.log("WBTC_ADDRESS:", address(mockWBTC));
        console.log("LSTBTC_ADDRESS:", address(mockLstBTC));
        
        vm.stopBroadcast();
    }
}