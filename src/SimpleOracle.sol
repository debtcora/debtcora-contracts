// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts-upgradeable/access/AccessControlUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";

/**
 * @title SimpleOracle
 * @notice Simple oracle for price feeds with manual updates
 * @dev Designed for integration with external price feeds
 */
contract SimpleOracle is AccessControlUpgradeable, UUPSUpgradeable {
    
    bytes32 public constant PRICE_UPDATER_ROLE = keccak256("PRICE_UPDATER_ROLE");
    
    struct PriceData {
        uint256 price;      // Price in 18 decimals
        uint256 updatedAt;  // Timestamp of last update
    }
    
    mapping(address => PriceData) public prices;
    uint256 public constant STALENESS_THRESHOLD = 1 hours;
    
    event PriceUpdated(address indexed token, uint256 price, uint256 timestamp);
    
    error StalePrice();
    error InvalidPrice();

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    function initialize() external initializer {
        __AccessControl_init();
        __UUPSUpgradeable_init();
        
        _grantRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _grantRole(PRICE_UPDATER_ROLE, msg.sender);
    }

    /**
     * @notice Get price for a token
     * @param token Token address
     * @return price Price in 18 decimals
     * @return updatedAt Timestamp of last update
     */
    function getPrice(address token) external view returns (uint256 price, uint256 updatedAt) {
        PriceData memory data = prices[token];
        
        if (block.timestamp - data.updatedAt > STALENESS_THRESHOLD) {
            revert StalePrice();
        }
        
        return (data.price, data.updatedAt);
    }

    /**
     * @notice Update price for a token
     * @param token Token address
     * @param price New price in 18 decimals
     */
    function updatePrice(address token, uint256 price) external onlyRole(PRICE_UPDATER_ROLE) {
        if (price == 0) revert InvalidPrice();
        
        prices[token] = PriceData({
            price: price,
            updatedAt: block.timestamp
        });
        
        emit PriceUpdated(token, price, block.timestamp);
    }

    /**
     * @notice Batch update prices
     * @param tokens Array of token addresses
     * @param _prices Array of prices
     */
    function batchUpdatePrices(address[] calldata tokens, uint256[] calldata _prices) 
        external 
        onlyRole(PRICE_UPDATER_ROLE) 
    {
        require(tokens.length == _prices.length, "Array length mismatch");
        
        for (uint256 i = 0; i < tokens.length; i++) {
            if (_prices[i] == 0) revert InvalidPrice();
            
            prices[tokens[i]] = PriceData({
                price: _prices[i],
                updatedAt: block.timestamp
            });
            
            emit PriceUpdated(tokens[i], _prices[i], block.timestamp);
        }
    }

    function _authorizeUpgrade(address newImplementation) 
        internal 
        onlyRole(DEFAULT_ADMIN_ROLE) 
        override 
    {}
}