// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts-upgradeable/access/AccessControlUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/security/PausableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/security/ReentrancyGuardUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

interface IYieldSource {
    function deposit(uint256 amount) external returns (uint256 shares);
    function withdraw(uint256 shares) external returns (uint256 amount);
    function balanceOf(address account) external view returns (uint256);
    function totalAssets() external view returns (uint256);
    function harvest() external returns (uint256 rewards);
    function getRewardTokens() external view returns (address[] memory);
}

/**
 * @title LstBTCStrategy
 * @notice Strategy for lstBTC yield generation
 * @dev Strategy that deposits lstBTC into yield sources and harvests rewards
 */
contract LstBTCStrategy is 
    AccessControlUpgradeable,
    PausableUpgradeable,
    ReentrancyGuardUpgradeable,
    UUPSUpgradeable
{
    using SafeERC20 for IERC20;

    // Roles
    bytes32 public constant VAULT_ROLE = keccak256("VAULT_ROLE");
    bytes32 public constant STRATEGIST_ROLE = keccak256("STRATEGIST_ROLE");

    // State variables
    IERC20 public lstBTC;
    IYieldSource public yieldSource;
    
    // Performance tracking
    uint256 public totalDeposited;
    uint256 public totalHarvested;
    uint256 public lastHarvest;
    
    // Strategy parameters
    uint256 public performanceFee; // basis points
    uint256 public constant MAX_PERFORMANCE_FEE = 2000; // 20%
    uint256 public constant BASIS_POINTS = 10000;
    
    address public feeRecipient;
    
    // Emergency parameters
    bool public emergencyExit;
    
    // Events
    event Deposited(uint256 amount, uint256 shares);
    event Withdrawn(uint256 shares, uint256 amount);
    event Harvested(uint256 rewards, uint256 fee);
    event YieldSourceUpdated(address indexed newYieldSource);
    event PerformanceFeeUpdated(uint256 newFee);
    event FeeRecipientUpdated(address indexed newRecipient);
    event EmergencyExitEnabled();

    error OnlyVault();
    error InvalidFee();
    error ZeroAmount();
    error EmergencyExitActive();
    error InsufficientBalance();

    modifier onlyVault() {
        if (!hasRole(VAULT_ROLE, msg.sender)) revert OnlyVault();
        _;
    }

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    /**
     * @notice Initialize the strategy
     * @param _lstBTC lstBTC token address
     * @param _yieldSource Yield source contract
     * @param _performanceFee Performance fee in basis points
     * @param _feeRecipient Fee recipient address
     */
    function initialize(
        address _lstBTC,
        address _yieldSource,
        uint256 _performanceFee,
        address _feeRecipient
    ) external initializer {
        __AccessControl_init();
        __Pausable_init();
        __ReentrancyGuard_init();
        __UUPSUpgradeable_init();

        _grantRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _grantRole(STRATEGIST_ROLE, msg.sender);

        lstBTC = IERC20(_lstBTC);
        yieldSource = IYieldSource(_yieldSource);
        
        if (_performanceFee > MAX_PERFORMANCE_FEE) revert InvalidFee();
        performanceFee = _performanceFee;
        feeRecipient = _feeRecipient;
    }

    /**
     * @notice Deposit lstBTC into the strategy
     * @param amount Amount to deposit
     */
    function deposit(uint256 amount) external onlyVault nonReentrant whenNotPaused {
        if (amount == 0) revert ZeroAmount();
        if (emergencyExit) revert EmergencyExitActive();

        lstBTC.safeTransferFrom(msg.sender, address(this), amount);
        
        // Deposit into yield source
        lstBTC.approve(address(yieldSource), amount);
        uint256 shares = yieldSource.deposit(amount);
        
        totalDeposited += amount;
        
        emit Deposited(amount, shares);
    }

    /**
     * @notice Withdraw lstBTC from the strategy
     * @param amount Amount to withdraw
     * @return withdrawn Actual amount withdrawn
     */
    function withdraw(uint256 amount) external onlyVault nonReentrant returns (uint256 withdrawn) {
        if (amount == 0) revert ZeroAmount();
        
        uint256 balance = balanceOf();
        if (amount > balance) revert InsufficientBalance();
        
        // Calculate shares to withdraw
        uint256 totalShares = yieldSource.balanceOf(address(this));
        uint256 totalAssets = yieldSource.totalAssets();
        uint256 sharesToWithdraw = (amount * totalShares) / totalAssets;
        
        // Withdraw from yield source
        withdrawn = yieldSource.withdraw(sharesToWithdraw);
        
        // Transfer to vault (msg.sender) which will handle user transfer
        lstBTC.safeTransfer(msg.sender, withdrawn);
        
        emit Withdrawn(sharesToWithdraw, withdrawn);
    }

    /**
     * @notice Harvest rewards from yield source
     * @return harvested Amount of rewards harvested (net of fees)
     */
    function harvest() external onlyRole(STRATEGIST_ROLE) nonReentrant returns (uint256 harvested) {
        // Harvest from yield source
        uint256 rewards = yieldSource.harvest();
        
        if (rewards > 0) {
            // Calculate performance fee
            uint256 fee = (rewards * performanceFee) / BASIS_POINTS;
            harvested = rewards - fee;
            
            // Send fee to recipient
            if (fee > 0) {
                lstBTC.safeTransfer(feeRecipient, fee);
            }
            
            // Re-invest the rest
            lstBTC.approve(address(yieldSource), harvested);
            yieldSource.deposit(harvested);
            
            totalHarvested += rewards;
            lastHarvest = block.timestamp;
            
            emit Harvested(rewards, fee);
        }
    }

    /**
     * @notice Get current balance of strategy
     * @return Current balance in lstBTC
     */
    function balanceOf() public view returns (uint256) {
        if (address(yieldSource) == address(0)) {
            return lstBTC.balanceOf(address(this));
        }
        
        uint256 shares = yieldSource.balanceOf(address(this));
        if (shares == 0) {
            return lstBTC.balanceOf(address(this));
        }
        
        uint256 totalShares = yieldSource.balanceOf(address(this));
        uint256 totalAssets = yieldSource.totalAssets();
        
        return (shares * totalAssets) / totalShares;
    }

    /**
     * @notice Get total supply (for vault compatibility)
     * @return Total assets managed by strategy
     */
    function totalSupply() external view returns (uint256) {
        return balanceOf();
    }

    /**
     * @notice Get strategy performance metrics
     * @return totalReturn Total return generated
     * @return apy Approximate APY (basis points)
     */
    function getPerformanceMetrics() external view returns (uint256 totalReturn, uint256 apy) {
        if (totalDeposited == 0) return (0, 0);
        
        uint256 currentBalance = balanceOf();
        totalReturn = currentBalance > totalDeposited ? currentBalance - totalDeposited : 0;
        
        // Simple APY calculation (not time-weighted)
        if (totalDeposited > 0) {
            apy = (totalReturn * BASIS_POINTS) / totalDeposited;
        }
    }

    /**
     * @notice Check if harvest is profitable
     * @return profitable True if harvest would be profitable
     * @return estimatedRewards Estimated rewards from harvest
     */
    function harvestProfitable() external view returns (bool profitable, uint256 estimatedRewards) {
        // In a real implementation, this would check gas costs vs rewards
        // For simplicity, always return true if there are pending rewards
        
        // This is a simplified check - real implementation would query yield source
        uint256 timeSinceHarvest = block.timestamp - lastHarvest;
        profitable = timeSinceHarvest > 1 hours; // Harvest at least every hour
        estimatedRewards = 0; // Would calculate based on yield source
    }

    // Admin functions
    function setYieldSource(address _yieldSource) external onlyRole(DEFAULT_ADMIN_ROLE) {
        yieldSource = IYieldSource(_yieldSource);
        emit YieldSourceUpdated(_yieldSource);
    }

    function setPerformanceFee(uint256 _fee) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (_fee > MAX_PERFORMANCE_FEE) revert InvalidFee();
        performanceFee = _fee;
        emit PerformanceFeeUpdated(_fee);
    }

    function setFeeRecipient(address _recipient) external onlyRole(DEFAULT_ADMIN_ROLE) {
        feeRecipient = _recipient;
        emit FeeRecipientUpdated(_recipient);
    }

    /**
     * @notice Enable emergency exit mode
     * @dev In emergency mode, no new deposits are allowed
     */
    function enableEmergencyExit() external onlyRole(DEFAULT_ADMIN_ROLE) {
        emergencyExit = true;
        emit EmergencyExitEnabled();
    }

    /**
     * @notice Emergency withdraw all funds
     * @dev Only available in emergency exit mode
     */
    function emergencyWithdrawAll() external onlyRole(DEFAULT_ADMIN_ROLE) {
        require(emergencyExit, "Emergency exit not enabled");
        
        // Withdraw all from yield source
        uint256 shares = yieldSource.balanceOf(address(this));
        if (shares > 0) {
            yieldSource.withdraw(shares);
        }
        
        // Send all lstBTC to admin
        uint256 balance = lstBTC.balanceOf(address(this));
        if (balance > 0) {
            lstBTC.safeTransfer(msg.sender, balance);
        }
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