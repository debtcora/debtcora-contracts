// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Script.sol";
import "../src/CustodianAdapter.sol";

contract TestScript is Script {
    address constant CUSTODIAN_ADDRESS = 0x50EEf481cae4250d252Ae577A09bF514f224C6C4;
    address constant VAULT_ADDRESS = 0xDEb1E9a6Be7Baf84208BB6E10aC9F9bbE1D70809;

    function run() external {
        vm.startBroadcast();
        
        CustodianAdapter custodian = CustodianAdapter(CUSTODIAN_ADDRESS);
        
        console.log("Testing custodian access...");
        
        // Check if we have admin role
        bytes32 adminRole = 0x00; // DEFAULT_ADMIN_ROLE
        bool hasAdmin = custodian.hasRole(adminRole, msg.sender);
        console.log("Has admin role:", hasAdmin);
        
        if (hasAdmin) {
            console.log("Granting operator role...");
            bytes32 operatorRole = keccak256("OPERATOR_ROLE");
            custodian.grantRole(operatorRole, VAULT_ADDRESS);
            console.log("Operator role granted");
        }
        
        vm.stopBroadcast();
    }
}