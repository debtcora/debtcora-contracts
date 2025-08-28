// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Script.sol";
import "../src/BTCVault.sol";
import "../src/CustodianAdapter.sol";
import "../src/LstBTCStrategy.sol";
import "../src/SimpleOracle.sol";
import "../src/MockERC20.sol";

contract ConfigureScript is Script {
    address constant VAULT_ADDRESS = 0xDEb1E9a6Be7Baf84208BB6E10aC9F9bbE1D70809;
    address constant CUSTODIAN_ADDRESS = 0x50EEf481cae4250d252Ae577A09bF514f224C6C4;
    address constant STRATEGY_ADDRESS = 0x62c20Aa1e0272312BC100b4e23B4DC1Ed96dD7D1;
    address constant ORACLE_ADDRESS = 0xDB8cFf278adCCF9E9b5da745B44E754fC4EE3C76;
    address constant WBTC_ADDRESS = 0x5b73C5498c1E3b4dbA84de0F1833c4a029d90519;
    address constant LSTBTC_ADDRESS = 0x7FA9385bE102ac3EAc297483Dd6233D62b3e1496;

    function run() external {
        vm.startBroadcast();
        
        CustodianAdapter custodian = CustodianAdapter(CUSTODIAN_ADDRESS);
        LstBTCStrategy strategy = LstBTCStrategy(STRATEGY_ADDRESS);
        MockERC20 lstBTC = MockERC20(LSTBTC_ADDRESS);
        
        console.log("=== CONFIGURING VAULT SETUP ===");
        
        // 1. Grant OPERATOR_ROLE to vault in custodian adapter
        bytes32 operatorRole = keccak256("OPERATOR_ROLE");
        custodian.grantRole(operatorRole, VAULT_ADDRESS);
        console.log("Granted OPERATOR_ROLE to vault in custodian");
        
        // 2. Grant VAULT_ROLE to vault in strategy
        bytes32 vaultRole = keccak256("VAULT_ROLE");
        strategy.grantRole(vaultRole, VAULT_ADDRESS);
        console.log("Granted VAULT_ROLE to vault in strategy");
        
        // 3. Set conversion rates (1:1 for MVP)
        address[] memory tokens = new address[](2);
        uint256[] memory rates = new uint256[](2);
        
        tokens[0] = WBTC_ADDRESS;
        tokens[1] = LSTBTC_ADDRESS;
        rates[0] = 1e18; // 1:1 conversion rate
        rates[1] = 1e18; // 1:1 conversion rate
        
        custodian.batchUpdateRates(tokens, rates);
        console.log("Set conversion rates for wBTC and lstBTC");
        
        // 4. Fund custodian with lstBTC for conversions
        uint256 fundAmount = 100000 ether; // 100k lstBTC
        lstBTC.mint(CUSTODIAN_ADDRESS, fundAmount);
        console.log("Funded custodian with lstBTC:", fundAmount / 1e18);
        
        console.log("");
        console.log("=== CONFIGURATION COMPLETE ===");
        console.log("Vault is ready for deposits!");
        console.log("");
        console.log("Next steps:");
        console.log("1. Users can get test tokens via faucet()");
        console.log("2. Users can deposit wBTC/lstBTC into vault");
        console.log("3. Users can withdraw vault shares");
        
        vm.stopBroadcast();
    }
}