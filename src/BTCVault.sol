// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts-upgradeable/token/ERC20/ERC20Upgradeable.sol";
import "@openzeppelin/contracts-upgradeable/security/PausableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/access/AccessControlUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/security/ReentrancyGuardUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

interface IStrategy {
    function harvest() external returns (uint256 harvested);
    function deposit(uint256 amount) external;
    function withdraw(uint256 amount) external returns (uint256 withdrawn);
    function balanceOf() external view returns (uint256);
    function totalSupply() external view returns (uint256);
}

interface ICustodianAdapter {
    function convertToLstBTC(address token, uint256 amount) external returns (uint256 lstBTCAmount);
    function getConversionRate(address token) external view returns (uint256 rate);
    function lstBTC() external view returns (address);
}

/**
 * @title BTCVault
 * @notice Vault for wBTC and LST deposits with lstBTC yield farming
 * @dev UUPS upgradeable vault following minimal proxy pattern for gas efficiency
 */
contract BTCVault is 
    ERC20Upgradeable,
    PausableUpgradeable,
    AccessControlUpgradeable,
    ReentrancyGuardUpgradeable,
    UUPSUpgradeable
{
    using SafeERC20 for IERC20;

    // Roles
    bytes32 public constant STRATEGIST_ROLE = keccak256("STRATEGIST_ROLE");
    bytes32 public constant EMERGENCY_ROLE = keccak256("EMERGENCY_ROLE");

    // State variables
    mapping(address => bool) public supportedTokens;
    address[] public tokenList;
    IStrategy public strategy;
    ICustodianAdapter public custodianAdapter;
    
    // Constants
    uint256 public constant MAX_BASIS_POINTS = 10000;
    uint256 public constant MAX_DEPOSIT_FEE = 100; // 1%
    uint256 public constant MAX_WITHDRAWAL_FEE = 100; // 1%
    
    // Fees (in basis points)
    uint256 public depositFee;
    uint256 public withdrawalFee;
    
    // TVL limits
    uint256 public maxTotalSupply;
    
    // Events
    event Deposit(address indexed user, address indexed token, uint256 amount, uint256 shares);
    event Withdrawal(address indexed user, uint256 shares, uint256 amount);
    event Harvest(uint256 harvested);
    event TokenAdded(address indexed token);
    event TokenRemoved(address indexed token);
    event StrategyUpdated(address indexed newStrategy);
    event FeesUpdated(uint256 depositFee, uint256 withdrawalFee);

    error TokenNotSupported();
    error InvalidAmount();
    error MaxSupplyExceeded();
    error InvalidFee();
    error NoShares();

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    /**
     * @notice Initialize the vault
     * @param _strategy Strategy contract address
     * @param _custodianAdapter Custodian adapter address
     * @param _supportedTokens Array of supported token addresses
     * @param _maxTotalSupply Maximum total supply (TVL limit)
     */
    function initialize(
        address _strategy,
        address _custodianAdapter,
        address[] memory _supportedTokens,
        uint256 _maxTotalSupply
    ) external initializer {
        __ERC20_init("BTC Vault Shares", "vBTC");
        __Pausable_init();
        __AccessControl_init();
        __ReentrancyGuard_init();
        __UUPSUpgradeable_init();

        _grantRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _grantRole(STRATEGIST_ROLE, msg.sender);
        _grantRole(EMERGENCY_ROLE, msg.sender);

        strategy = IStrategy(_strategy);
        custodianAdapter = ICustodianAdapter(_custodianAdapter);
        maxTotalSupply = _maxTotalSupply;

        // Add supported tokens
        for (uint256 i = 0; i < _supportedTokens.length; i++) {
            _addToken(_supportedTokens[i]);
        }
    }

    /**
     * @notice Deposit supported tokens and receive vault shares
     * @param token Token address to deposit
     * @param amount Amount to deposit
     * @return shares Amount of shares minted
     */
    function deposit(address token, uint256 amount) 
        external 
        nonReentrant 
        whenNotPaused 
        returns (uint256 shares) 
    {
        if (!supportedTokens[token]) revert TokenNotSupported();
        if (amount == 0) revert InvalidAmount();

        // Calculate fee before transfer to optimize
        uint256 fee = (amount * depositFee) / MAX_BASIS_POINTS;
        uint256 netAmount = amount - fee;
        
        // Validate early to save gas on revert
        uint256 estimatedShares = totalSupply() == 0 ? netAmount : (netAmount * totalSupply()) / strategy.balanceOf();
        if (totalSupply() + estimatedShares > maxTotalSupply) revert MaxSupplyExceeded();

        IERC20(token).safeTransferFrom(msg.sender, address(this), amount);

        // Convert to lstBTC via custodian (single approval, no SafeERC20)
        IERC20(token).approve(address(custodianAdapter), netAmount);
        uint256 lstBTCAmount = custodianAdapter.convertToLstBTC(token, netAmount);

        // Calculate actual shares
        shares = _convertToShares(lstBTCAmount);
        _mint(msg.sender, shares);

        // Single approval + deposit (no SafeERC20 for known addresses)
        IERC20(custodianAdapter.lstBTC()).approve(address(strategy), lstBTCAmount);
        strategy.deposit(lstBTCAmount);

        emit Deposit(msg.sender, token, amount, shares);
    }

    /**
     * @notice Withdraw shares and receive underlying assets
     * @param shares Amount of shares to burn
     * @return amount Amount of underlying assets returned
     */
    function withdraw(uint256 shares) 
        external 
        nonReentrant 
        whenNotPaused 
        returns (uint256 amount) 
    {
        if (shares == 0) revert InvalidAmount();
        if (balanceOf(msg.sender) < shares) revert NoShares();

        // Calculate underlying amount
        amount = _convertToAssets(shares);

        _burn(msg.sender, shares);

        // Withdraw from strategy to this vault
        uint256 withdrawn = strategy.withdraw(amount);

        // Apply withdrawal fee
        uint256 fee = (withdrawn * withdrawalFee) / MAX_BASIS_POINTS;
        uint256 netAmount = withdrawn - fee;

        // Transfer lstBTC to user (strategy sent tokens to vault)
        IERC20(custodianAdapter.lstBTC()).safeTransfer(msg.sender, netAmount);

        emit Withdrawal(msg.sender, shares, netAmount);
    }

    /**
     * @notice Harvest strategy rewards
     * @return harvested Amount harvested
     */
    function harvest() external onlyRole(STRATEGIST_ROLE) returns (uint256 harvested) {
        harvested = strategy.harvest();
        emit Harvest(harvested);
    }

    /**
     * @notice Get total assets under management
     */
    function totalAssets() public view returns (uint256) {
        return strategy.balanceOf();
    }

    /**
     * @notice Convert shares to assets
     */
    function convertToAssets(uint256 shares) external view returns (uint256) {
        return _convertToAssets(shares);
    }

    /**
     * @notice Convert assets to shares
     */
    function convertToShares(uint256 assets) external view returns (uint256) {
        return _convertToShares(assets);
    }

    // Internal functions
    function _convertToShares(uint256 assets) internal view returns (uint256) {
        uint256 supply = totalSupply();
        return supply == 0 ? assets : (assets * supply) / totalAssets();
    }

    function _convertToAssets(uint256 shares) internal view returns (uint256) {
        uint256 supply = totalSupply();
        return supply == 0 ? shares : (shares * totalAssets()) / supply;
    }

    function _addToken(address token) internal {
        if (!supportedTokens[token]) {
            supportedTokens[token] = true;
            tokenList.push(token);
            emit TokenAdded(token);
        }
    }

    // Admin functions
    function addToken(address token) external onlyRole(DEFAULT_ADMIN_ROLE) {
        _addToken(token);
    }

    function removeToken(address token) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (supportedTokens[token]) {
            supportedTokens[token] = false;
            // Note: Keep token in array to avoid O(n) removal cost
            // Array only used for enumeration, supportedTokens mapping is source of truth
            emit TokenRemoved(token);
        }
    }

    function setStrategy(address _strategy) external onlyRole(DEFAULT_ADMIN_ROLE) {
        strategy = IStrategy(_strategy);
        emit StrategyUpdated(_strategy);
    }

    function setFees(uint256 _depositFee, uint256 _withdrawalFee) 
        external 
        onlyRole(DEFAULT_ADMIN_ROLE) 
    {
        if (_depositFee > MAX_DEPOSIT_FEE || _withdrawalFee > MAX_WITHDRAWAL_FEE) {
            revert InvalidFee();
        }
        depositFee = _depositFee;
        withdrawalFee = _withdrawalFee;
        emit FeesUpdated(_depositFee, _withdrawalFee);
    }

    function setMaxTotalSupply(uint256 _maxTotalSupply) external onlyRole(DEFAULT_ADMIN_ROLE) {
        maxTotalSupply = _maxTotalSupply;
    }

    // Emergency functions
    function pause() external onlyRole(EMERGENCY_ROLE) {
        _pause();
    }

    function unpause() external onlyRole(EMERGENCY_ROLE) {
        _unpause();
    }

    // UUPS upgrade authorization
    function _authorizeUpgrade(address newImplementation) 
        internal 
        onlyRole(DEFAULT_ADMIN_ROLE) 
        override 
    {}
}