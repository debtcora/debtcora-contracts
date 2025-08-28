// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Script.sol";
import "../src/BTCVault.sol";
import "../src/CustodianAdapter.sol";
import "../src/LstBTCStrategy.sol";
import "../src/SimpleOracle.sol";
import "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";

/**
 * @title DeployProduction
 * @notice Production deployment script for Core DAO mainnet
 * @dev Deploy with: forge script script/DeployProduction.s.sol --rpc-url core_dao --broadcast --verify
 */
contract DeployProduction is Script {
    
    // Production configuration
    address constant CORE_DAO_MULTISIG = 0x0000000000000000000000000000000000000000; // Update before deployment
    address constant WBTC_CORE = 0x0000000000000000000000000000000000000000; // Update before deployment  
    address constant LSTBTC_CORE = 0x0000000000000000000000000000000000000000; // Update before deployment
    
    uint256 constant MAX_TVL = 100 ether; // $100k limit
    uint256 constant PERFORMANCE_FEE = 1000; // 10%
    uint256 constant CONVERSION_COOLDOWN = 300; // 5 minutes
    uint256 constant MAX_DAILY_VOLUME = 10 ether; // 10 BTC daily limit
    
    function run() external {
        vm.startBroadcast();
        
        console.log("Deploying to Core DAO...");
        console.log("Deployer:", msg.sender);
        console.log("Balance:", msg.sender.balance);
        
        // 1. Deploy implementation contracts
        console.log("\n=== Deploying Implementations ===");
        BTCVault vaultImpl = new BTCVault();
        CustodianAdapter custodianImpl = new CustodianAdapter();
        LstBTCStrategy strategyImpl = new LstBTCStrategy();
        SimpleOracle oracleImpl = new SimpleOracle();
        
        console.log("BTCVault Implementation:", address(vaultImpl));
        console.log("CustodianAdapter Implementation:", address(custodianImpl));
        console.log("LstBTCStrategy Implementation:", address(strategyImpl));
        console.log("SimpleOracle Implementation:", address(oracleImpl));
        
        // 2. Deploy and initialize Oracle
        console.log("\n=== Deploying Oracle ===");
        SimpleOracle oracle = SimpleOracle(address(new ERC1967Proxy(
            address(oracleImpl),
            abi.encodeCall(SimpleOracle.initialize, ())
        )));
        console.log("Oracle Proxy:", address(oracle));
        
        // 3. Deploy and initialize Strategy  
        console.log("\n=== Deploying Strategy ===");
        LstBTCStrategy strategy = LstBTCStrategy(address(new ERC1967Proxy(
            address(strategyImpl),
            abi.encodeCall(LstBTCStrategy.initialize, (
                LSTBTC_CORE,
                address(0), // Yield source to be configured post-deployment
                PERFORMANCE_FEE,
                CORE_DAO_MULTISIG
            ))
        )));
        console.log("Strategy Proxy:", address(strategy));
        
        // 4. Deploy and initialize CustodianAdapter
        console.log("\n=== Deploying Custodian Adapter ===");
        CustodianAdapter custodianAdapter = CustodianAdapter(address(new ERC1967Proxy(
            address(custodianImpl),
            abi.encodeCall(CustodianAdapter.initialize, (
                LSTBTC_CORE,
                address(oracle),
                CONVERSION_COOLDOWN,
                MAX_DAILY_VOLUME
            ))
        )));
        console.log("CustodianAdapter Proxy:", address(custodianAdapter));
        
        // 5. Deploy and initialize Vault
        console.log("\n=== Deploying Vault ===");
        address[] memory supportedTokens = new address[](1);
        supportedTokens[0] = WBTC_CORE;
        
        BTCVault vault = BTCVault(address(new ERC1967Proxy(
            address(vaultImpl),
            abi.encodeCall(BTCVault.initialize, (
                address(strategy),
                address(custodianAdapter),
                supportedTokens,
                MAX_TVL
            ))
        )));
        console.log("BTCVault Proxy:", address(vault));
        
        // 6. Setup roles and permissions
        console.log("\n=== Setting up Roles ===");
        strategy.grantRole(strategy.VAULT_ROLE(), address(vault));
        strategy.grantRole(strategy.STRATEGIST_ROLE(), address(vault));
        custodianAdapter.grantRole(custodianAdapter.OPERATOR_ROLE(), address(vault));
        
        // 7. Transfer ownership to multisig
        console.log("\n=== Transferring to Multisig ===");
        vault.grantRole(vault.DEFAULT_ADMIN_ROLE(), CORE_DAO_MULTISIG);
        strategy.grantRole(strategy.DEFAULT_ADMIN_ROLE(), CORE_DAO_MULTISIG);
        custodianAdapter.grantRole(custodianAdapter.DEFAULT_ADMIN_ROLE(), CORE_DAO_MULTISIG);
        oracle.grantRole(oracle.DEFAULT_ADMIN_ROLE(), CORE_DAO_MULTISIG);
        
        // Revoke deployer admin rights
        vault.revokeRole(vault.DEFAULT_ADMIN_ROLE(), msg.sender);
        strategy.revokeRole(strategy.DEFAULT_ADMIN_ROLE(), msg.sender);
        custodianAdapter.revokeRole(custodianAdapter.DEFAULT_ADMIN_ROLE(), msg.sender);
        oracle.revokeRole(oracle.DEFAULT_ADMIN_ROLE(), msg.sender);
        
        console.log("\n=== Deployment Summary ===");
        console.log("Vault:", address(vault));
        console.log("Strategy:", address(strategy));
        console.log("CustodianAdapter:", address(custodianAdapter));
        console.log("Oracle:", address(oracle));
        console.log("Owner:", CORE_DAO_MULTISIG);
        console.log("Max TVL:", MAX_TVL);
        
        vm.stopBroadcast();
    }
}