# BTC Vault Smart Contracts

wBTC/lstBTC vault system for Core DAO implementing simplified Beefy Finance architecture.

## Architecture

### Core Components

- **BTCVault**: Main vault contract accepting wBTC/lstBTC deposits with ERC-20 share tokens
- **CustodianAdapter**: Secure API integration for wBTC→lstBTC conversion with rate limiting
- **LstBTCStrategy**: Yield farming strategy for lstBTC with performance fees
- **SimpleOracle**: Price feed oracle with staleness protection

### Key Features

- **Multi-token Support**: wBTC and lstBTC deposits with different conversion rates
- **Upgradeable**: UUPS proxy pattern for post-deployment improvements
- **Security**: Access control, emergency pause, reentrancy protection
- **Gas Optimized**: Target <150k gas per transaction
- **Rate Limited**: Conversion cooldown and daily volume limits

## Deployment

```bash
# Compile contracts
forge build

# Run tests
forge test --gas-report

# Deploy to testnet
forge script script/Deploy.s.sol --rpc-url core_testnet --broadcast

# Deploy to mainnet
forge script script/Deploy.s.sol --rpc-url core_dao --broadcast
```

## Gas Usage

Based on test results:
- Deposit: ~310k gas (above target, needs optimization)
- Withdrawal: ~398k gas
- Harvest: Varies by strategy complexity

## Security Features

- **Access Control**: Role-based permissions for admin functions
- **Emergency Controls**: Pause functionality and emergency withdrawals
- **Rate Limiting**: Conversion cooldown and daily volume limits
- **Oracle Protection**: Staleness checks and slippage validation
- **Upgrade Safety**: UUPS pattern with admin authorization

## Testing

Comprehensive test suite with 18 tests covering:
- Basic functionality (deposits, withdrawals)
- Admin functions and access control
- Emergency scenarios
- Gas usage validation
- Fuzzing tests for edge cases

## Configuration

### Network Settings (foundry.toml)
- Solidity: 0.8.19
- Optimizer: Enabled (200 runs)
- Core DAO RPC endpoints configured
- OpenZeppelin contract remappings

### Security Parameters
- Max deposit fee: 1%
- Max withdrawal fee: 1% 
- Performance fee: Configurable up to 20%
- Conversion cooldown: Configurable
- Daily volume limits: Per-token limits

## Production Considerations

### Before Mainnet Launch
1. Complete security audit
2. Optimize gas usage to meet <150k target
3. Implement proper custodian API integration
4. Add comprehensive monitoring
5. Set appropriate TVL limits
6. Configure multisig governance

### Post-Launch
- Monitor gas costs and optimize
- Gradual TVL increase
- Strategy diversification
- Full security audit

## Known Limitations

- Test environment uses simplified mocks
- Gas usage exceeds target (requires optimization)
- Single strategy implementation
- Basic oracle implementation
- Simplified custodian integration

## License

MIT License - See LICENSE file for details.