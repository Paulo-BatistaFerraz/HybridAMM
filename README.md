# Hybrid AMM — Proprietary Automated Market Maker with Hybrid Bonding Curve

A custom Automated Market Maker built from scratch in Solidity with a **hybrid bonding curve** that dynamically switches between constant-sum (`x + y = k`) and constant-product (`x * y = k`) based on pool depth and price deviation.

This creates a more capital-efficient AMM that behaves like a traditional order book near the peg (low slippage) and like Uniswap far from the peg (infinite liquidity protection).

## The Novel Curve

The hybrid curve interpolates between constant-sum and constant-product using a **sigmoid blend weight**:

```
Let r = min(x, y) / max(x, y)           (imbalance ratio, 0 < r <= 1)
Let w = sigmoid(alpha * (r - threshold)) (smooth weight, 0 to 1)

Effective output:
    amountOut = w * constantSumOut + (1 - w) * constantProductOut
```

**Key properties:**
- **Balanced pool** (r ~ 1): w ~ 1, behaves like constant-sum (near-zero slippage)
- **Imbalanced pool** (r -> 0): w ~ 0, behaves like constant-product (can never drain)
- **Smooth transition**: sigmoid ensures no discontinuities or exploitable boundaries
- **On-chain exp()**: Taylor series approximation (7 terms, < 0.001% error)

```
     Price Impact
          |
Const     |\
Product   | \
(x*y=k)   |  \
          |   \
          |    \
          |     \----------- Hybrid Curve (smooth transition)
          |      \
          |       \
Const     |        \
Sum       |=========\===== Constant Sum (only near peg)
(x+y=k)   |          \
          |           \
          +------------------> Trade Size
            Balanced --> Imbalanced
```

## Architecture

The system is organized into 7 subsystems:

| # | Subsystem | Description |
|---|-----------|-------------|
| 1 | **Curve Math** | Hybrid curve formula, sigmoid blend, invariant calculation |
| 2 | **Pool Core** | Pool state, swap execution, flash loans, oracle observations |
| 3 | **Liquidity** | Concentrated positions (ERC-721), full-range LP tokens (ERC-20), range orders |
| 4 | **Fee Engine** | Dynamic fees: base + volatility premium + imbalance premium |
| 5 | **Oracle** | Ring buffer TWAP with binary search interpolation |
| 6 | **Periphery** | SwapRouter, Quoter, PoolFactory (CREATE2), Registry, Multicall |
| 7 | **Governance** | Two-step ownership, emergency brake (auto-unpause), timelock governor |

## Project Structure

```
hybrid-amm/
├── src/
│   ├── interfaces/     # 8 interface contracts
│   ├── curve/          # Curve math (8 files): HybridCurve, SigmoidBlend, TickMath, etc.
│   ├── pool/           # Pool core (6 files): HybridPool, PoolState, SwapExecutor, etc.
│   ├── liquidity/      # LP management (6 files): PositionManager, LPToken, RangeOrder, etc.
│   ├── fees/           # Fee engine (4 files): FeeEngine, VolatilityTracker, etc.
│   ├── oracle/         # Oracle (3 files): TWAPOracle, OracleLib, OracleObservation
│   ├── periphery/      # Router & factory (6 files): SwapRouter, PoolFactory, Quoter, etc.
│   ├── governance/     # Security (4 files): EmergencyBrake, PoolGovernor, etc.
│   └── libraries/      # Math libraries (9 files): FullMath, TickBitmap, etc.
├── test/
│   ├── unit/           # 16 unit test files
│   ├── integration/    # 6 integration test files
│   ├── fuzz/           # 4 fuzz test files
│   ├── invariant/      # 3 invariant tests + 3 handler contracts
│   ├── differential/   # 2 differential test files (vs Uniswap V2, vs constant-sum)
│   └── mocks/          # 5 mock contracts
├── script/             # 4 deployment/config scripts
├── docs/
│   ├── ARCHITECTURE.md # Full system architecture document
│   └── CURVE_MATH.md   # Mathematical derivation of the hybrid curve
├── foundry.toml
├── remappings.txt
└── README.md
```

## Build

```bash
# Install Foundry (if not installed)
curl -L https://foundry.paradigm.xyz | bash
foundryup

# Install dependencies
forge install OpenZeppelin/openzeppelin-contracts

# Build
forge build
```

## Test

```bash
# Run all tests
forge test

# Run with verbosity
forge test -vvv

# Run specific test category
forge test --match-path "test/unit/*"
forge test --match-path "test/integration/*"
forge test --match-path "test/fuzz/*"
forge test --match-path "test/invariant/*"
forge test --match-path "test/differential/*"

# Run a specific test
forge test --match-test "test_fullLifecycle"

# Run with gas reporting
forge test --gas-report
```

## Deploy

```bash
# Deploy full infrastructure
PRIVATE_KEY=0x... forge script script/Deploy.s.sol:DeployScript --rpc-url $RPC --broadcast --verify

# Create a new pool
PRIVATE_KEY=0x... FACTORY=0x... TOKEN_A=0x... TOKEN_B=0x... FEE=3000 \
  forge script script/CreatePool.s.sol:CreatePoolScript --rpc-url $RPC --broadcast

# Configure fees
PRIVATE_KEY=0x... FACTORY=0x... ACTION=enable_tier NEW_FEE=2500 TICK_SPACING=50 \
  forge script script/ConfigureFees.s.sol:ConfigureFeesScript --rpc-url $RPC --broadcast

# Gas benchmarks
forge script script/Benchmark.s.sol:BenchmarkScript
```

## Key Design Decisions

### Callback Pattern
Token transfers use the Uniswap V3 callback pattern: the pool sends output tokens first, then calls back the sender to verify payment arrived. This enables flash swaps and prevents reentrancy.

### Concentrated Liquidity
LPs can provide liquidity within specific price ranges (tick ranges) for higher capital efficiency. Positions are tracked as ERC-721 NFTs.

### Dynamic Fees
Fees adjust based on:
- **Base fee**: configurable per pool (e.g., 0.3%)
- **Volatility premium**: EMA of recent price changes
- **Imbalance premium**: quadratic function of reserve ratio deviation

### On-Chain Sigmoid
The sigmoid function `1 / (1 + exp(-x))` is computed on-chain using a 7-term Taylor series approximation of `exp()`. Input is clamped to [-42, 20] WAD to prevent overflow. Error is < 0.001% within the operating range.

### Two-Step Ownership
All governance operations use two-step ownership transfer (propose + accept) with configurable timelock delays to prevent accidental or malicious parameter changes.

## Fee Tiers

| Fee | Tick Spacing | Use Case |
|-----|-------------|----------|
| 100 (0.01%) | 1 | Stablecoin pairs |
| 500 (0.05%) | 10 | Correlated assets |
| 3000 (0.30%) | 60 | Standard pairs |
| 10000 (1.00%) | 200 | Exotic/volatile pairs |

## Curve Parameters

| Parameter | Range | Default | Description |
|-----------|-------|---------|-------------|
| `alpha` | 1-50 (WAD) | 10 | Sigmoid steepness. Higher = sharper transition |
| `threshold` | 0.5-0.99 (WAD) | 0.8 | Imbalance ratio at which weight = 0.5 |

## Security Considerations

- **No admin keys** for pool state: once deployed, pool parameters can only be changed through timelock governance
- **Emergency brake**: guardian can pause pools, with automatic unpause after configurable max duration (default 7 days)
- **Invariant protection**: hybrid invariant K is validated to never decrease after swaps
- **Reentrancy guard**: all pool entry points use a mutex lock
- **Custom errors**: gas-efficient error handling throughout
- **SafeTransfer**: handles non-standard ERC-20 tokens (missing return value)

## License

MIT
