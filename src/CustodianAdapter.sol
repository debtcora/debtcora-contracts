// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts-upgradeable/access/AccessControlUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/security/PausableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

interface IOracle {
    function getPrice(address token) external view returns (uint256 price, uint256 updatedAt);
}

/**
 * @title CustodianAdapter
 * @notice Adapter for custodian API integration with rate limiting and validation
 * @dev Handles conversion of wBTC/LSTs to lstBTC through custodian services
 */
contract CustodianAdapter is AccessControlUpgradeable, PausableUpgradeable, UUPSUpgradeable {
    using SafeERC20 for IERC20;

    // Roles
    bytes32 public constant OPERATOR_ROLE = keccak256("OPERATOR_ROLE");
    bytes32 public constant RATE_UPDATER_ROLE = keccak256("RATE_UPDATER_ROLE");

    // State variables
    IERC20 public lstBTC;
    IOracle public oracle;
    
    // Rate limiting
    mapping(address => uint256) public lastConversion;
    mapping(address => uint256) public dailyVolume;
    mapping(address => uint256) public lastVolumeReset;
    
    uint256 public conversionCooldown; // seconds
    uint256 public maxDailyVolume; // per token
    
    // Conversion rates (token => rate in 18 decimals)
    mapping(address => uint256) public conversionRates;
    mapping(address => uint256) public rateUpdatedAt;
    
    uint256 public constant RATE_STALENESS_THRESHOLD = 1 hours;
    uint256 public constant MAX_SLIPPAGE = 300; // 3%
    uint256 public constant BASIS_POINTS = 10000;
    
    // Events
    event ConversionRateUpdated(address indexed token, uint256 rate, uint256 timestamp);
    event Conversion(address indexed token, uint256 amountIn, uint256 amountOut, address indexed user);
    event RateLimitUpdated(uint256 cooldown, uint256 maxVolume);
    event OracleUpdated(address indexed newOracle);

    error RateTooOld();
    error ConversionCooldown();
    error DailyVolumeExceeded();
    error SlippageTooHigh();
    error InvalidRate();
    error TokenNotSupported();

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    /**
     * @notice Initialize the custodian adapter
     * @param _lstBTC lstBTC token address
     * @param _oracle Oracle contract address
     * @param _conversionCooldown Cooldown between conversions (seconds)
     * @param _maxDailyVolume Maximum daily volume per token
     */
    function initialize(
        address _lstBTC,
        address _oracle,
        uint256 _conversionCooldown,
        uint256 _maxDailyVolume
    ) external initializer {
        __AccessControl_init();
        __Pausable_init();
        __UUPSUpgradeable_init();

        _grantRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _grantRole(OPERATOR_ROLE, msg.sender);
        _grantRole(RATE_UPDATER_ROLE, msg.sender);

        lstBTC = IERC20(_lstBTC);
        oracle = IOracle(_oracle);
        conversionCooldown = _conversionCooldown;
        maxDailyVolume = _maxDailyVolume;
    }

    /**
     * @notice Convert supported token to lstBTC
     * @param token Token to convert from
     * @param amount Amount to convert
     * @return lstBTCAmount Amount of lstBTC received
     */
    function convertToLstBTC(address token, uint256 amount) 
        external 
        onlyRole(OPERATOR_ROLE) 
        whenNotPaused 
        returns (uint256 lstBTCAmount) 
    {
        // Rate limiting checks
        _checkRateLimit(token, amount);
        
        // Get conversion rate
        uint256 rate = getConversionRate(token);
        if (rate == 0) revert TokenNotSupported();
        
        // Validate rate freshness
        if (block.timestamp - rateUpdatedAt[token] > RATE_STALENESS_THRESHOLD) {
            revert RateTooOld();
        }
        
        // Calculate output amount
        lstBTCAmount = (amount * rate) / 1e18;
        
        // Validate against oracle (slippage protection)
        _validateConversion(token, amount, lstBTCAmount);
        
        // Transfer input token
        IERC20(token).safeTransferFrom(msg.sender, address(this), amount);
        
        // Transfer lstBTC (assumes this contract has sufficient balance)
        // In production, this would trigger custodian API call
        lstBTC.safeTransfer(msg.sender, lstBTCAmount);
        
        // Update volume tracking
        _updateVolume(token, amount);
        
        emit Conversion(token, amount, lstBTCAmount, msg.sender);
    }

    /**
     * @notice Get conversion rate for a token
     * @param token Token address
     * @return rate Conversion rate (18 decimals)
     */
    function getConversionRate(address token) public view returns (uint256 rate) {
        rate = conversionRates[token];
    }

    /**
     * @notice Check if conversion is allowed for user
     * @param token Token address
     * @param amount Amount to convert
     */
    function canConvert(address token, uint256 amount) external view returns (bool) {
        // Check cooldown
        if (block.timestamp < lastConversion[token] + conversionCooldown) {
            return false;
        }
        
        // Check daily volume
        uint256 today = block.timestamp / 1 days;
        uint256 lastReset = lastVolumeReset[token] / 1 days;
        uint256 currentVolume = today == lastReset ? dailyVolume[token] : 0;
        
        return currentVolume + amount <= maxDailyVolume;
    }

    // Internal functions
    function _checkRateLimit(address token, uint256 amount) internal {
        address user = tx.origin; // Use tx.origin to track actual user, not vault
        
        // Check cooldown
        if (block.timestamp < lastConversion[user] + conversionCooldown) {
            revert ConversionCooldown();
        }
        
        // Check daily volume
        uint256 today = block.timestamp / 1 days;
        uint256 lastReset = lastVolumeReset[token] / 1 days;
        
        if (today != lastReset) {
            dailyVolume[token] = 0;
            lastVolumeReset[token] = block.timestamp;
        }
        
        if (dailyVolume[token] + amount > maxDailyVolume) {
            revert DailyVolumeExceeded();
        }
    }

    function _updateVolume(address token, uint256 amount) internal {
        dailyVolume[token] += amount;
        lastConversion[tx.origin] = block.timestamp; // Use tx.origin for user tracking
    }

    function _validateConversion(address token, uint256 amountIn, uint256 amountOut) internal view {
        // Get oracle price for validation
        (uint256 oraclePrice, uint256 updatedAt) = oracle.getPrice(token);
        
        // Ensure oracle price is fresh (within 1 hour)
        if (block.timestamp - updatedAt > RATE_STALENESS_THRESHOLD) {
            revert RateTooOld();
        }
        
        // Calculate expected output based on oracle
        uint256 expectedOut = (amountIn * oraclePrice) / 1e18;
        
        // Check slippage
        uint256 slippage = expectedOut > amountOut 
            ? ((expectedOut - amountOut) * BASIS_POINTS) / expectedOut
            : ((amountOut - expectedOut) * BASIS_POINTS) / expectedOut;
            
        if (slippage > MAX_SLIPPAGE) {
            revert SlippageTooHigh();
        }
    }

    // Admin functions
    /**
     * @notice Update conversion rate for a token
     * @param token Token address
     * @param rate New conversion rate (18 decimals)
     */
    function updateConversionRate(address token, uint256 rate) 
        external 
        onlyRole(RATE_UPDATER_ROLE) 
    {
        if (rate == 0) revert InvalidRate();
        
        conversionRates[token] = rate;
        rateUpdatedAt[token] = block.timestamp;
        
        emit ConversionRateUpdated(token, rate, block.timestamp);
    }

    /**
     * @notice Batch update conversion rates
     * @param tokens Array of token addresses
     * @param rates Array of conversion rates
     */
    function batchUpdateRates(address[] calldata tokens, uint256[] calldata rates) 
        external 
        onlyRole(RATE_UPDATER_ROLE) 
    {
        require(tokens.length == rates.length, "Array length mismatch");
        
        for (uint256 i = 0; i < tokens.length; i++) {
            if (rates[i] == 0) revert InvalidRate();
            
            conversionRates[tokens[i]] = rates[i];
            rateUpdatedAt[tokens[i]] = block.timestamp;
            
            emit ConversionRateUpdated(tokens[i], rates[i], block.timestamp);
        }
    }

    function setRateLimit(uint256 _cooldown, uint256 _maxVolume) 
        external 
        onlyRole(DEFAULT_ADMIN_ROLE) 
    {
        conversionCooldown = _cooldown;
        maxDailyVolume = _maxVolume;
        emit RateLimitUpdated(_cooldown, _maxVolume);
    }

    function setOracle(address _oracle) external onlyRole(DEFAULT_ADMIN_ROLE) {
        oracle = IOracle(_oracle);
        emit OracleUpdated(_oracle);
    }

    /**
     * @notice Emergency withdrawal of tokens
     * @param token Token to withdraw
     * @param amount Amount to withdraw
     */
    function emergencyWithdraw(address token, uint256 amount) 
        external 
        onlyRole(DEFAULT_ADMIN_ROLE) 
    {
        IERC20(token).safeTransfer(msg.sender, amount);
    }

    function pause() external onlyRole(DEFAULT_ADMIN_ROLE) {
        _pause();
    }

    function unpause() external onlyRole(DEFAULT_ADMIN_ROLE) {
        _unpause();
    }

    // UUPS upgrade authorization
    function _authorizeUpgrade(address newImplementation) 
        internal 
        onlyRole(DEFAULT_ADMIN_ROLE) 
        override 
    {}
}