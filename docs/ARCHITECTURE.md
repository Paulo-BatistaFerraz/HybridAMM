# Proprietary AMM (Hybrid Bonding Curve) — Full Architecture

> **Target:** ~10,000 lines of Solidity + Tests | Foundry project | 7 subsystems | Novel curve design

---

## What We're Building

A custom Automated Market Maker built from scratch in Solidity with a **hybrid bonding curve** that dynamically switches between constant-sum (`x + y = k`) and constant-product (`x * y = k`) based on pool depth and price deviation. This creates a more capital-efficient AMM that behaves like a traditional order book near the peg (low slippage) and like Uniswap far from the peg (infinite liquidity). Coming from an order book background, this is "replacing the book with a formula."

```
┌─────────────────────┐                           ┌──────────────────────────────────────────────┐
│      TRADERS        │                           │           HYBRID AMM                          │
│                     │   swap(tokenIn, amtIn)    │                                              │
│  Trader A ──────────────────────────────────▶   │  SwapRouter.sol                              │
│  Trader B ──────────────────────────────────▶   │    │                                         │
│                     │                           │    ▼                                         │
│                     │                           │  HybridPool.sol                              │
│                     │                           │    │                                         │
│                     │                           │    ├── HybridCurve.sol (constant-sum ↔ product)│
│                     │                           │    ├── ConcentratedLiquidity.sol (ticks)      │
│                     │                           │    ├── FeeEngine.sol (dynamic fees)           │
│                     │                           │    └── TWAP Oracle                            │
│                     │                           │                                              │
│  LP 1 ─────────────────────────────────────▶   │  LiquidityManager.sol                        │
│  LP 2 ─────────────────────────────────────▶   │    ├── addLiquidity()                        │
│                     │                           │    ├── removeLiquidity()                     │
│                     │                           │    └── LP NFT positions                      │
│                     │                           │                                              │
│                     │                           │  Governance & Security                        │
│                     │                           │    ├── PoolFactory.sol                       │
│                     │                           │    ├── PoolGovernor.sol                      │
│                     │                           │    └── EmergencyBrake.sol                    │
└─────────────────────┘                           └──────────────────────────────────────────────┘
```

---

## The Novel Curve: Hybrid Constant-Sum / Constant-Product

### The Problem with Existing AMMs

- **Constant Product (x*y=k)**: Infinite price range, but high slippage near equilibrium. Uniswap V2 wastes liquidity across impossible prices.
- **Constant Sum (x+y=k)**: Zero slippage at peg, but reserves can be fully drained. Only works for pegged assets.
- **StableSwap (Curve)**: Great for pegged assets, but the `A` amplification parameter is static and needs manual tuning.

### Our Solution: Dynamic Hybrid Curve

The hybrid curve interpolates between constant-sum and constant-product based on **pool imbalance ratio**:

```
Let r = min(x, y) / max(x, y)   (imbalance ratio, 0 < r ≤ 1)
Let w = sigmoid(α * (r - threshold))   (smooth weight, 0 to 1)

Effective invariant:
    w * (x + y) + (1 - w) * (x * y) = k_hybrid

When pool is balanced (r ≈ 1):  w ≈ 1 → behaves like constant-sum (low slippage)
When pool is imbalanced (r → 0): w ≈ 0 → behaves like constant-product (safe, can't drain)
```

The sigmoid transition creates a **smooth, continuous** curve — no discontinuities, no arbitrage at the boundary.

```
         Price Impact
              │
    Const     │╲
    Product   │ ╲
    (x*y=k)   │  ╲
              │   ╲
              │    ╲
              │     ╲────────── Our Hybrid Curve
              │      ╲         (smooth transition)
              │       ╲
    Const     │        ╲
    Sum       │─────────╲───── Constant Sum (x+y=k)
    (x+y=k)   │          ╲    (only near peg)
              │           ╲
              └────────────────── Trade Size
                Balanced ──▶ Imbalanced
```

---

## The 7 Subsystems

| # | Subsystem | What It Does | Lines |
|---|-----------|-------------|-------|
| 1 | **Curve Math** | Hybrid curve formula, swap math, price calculations, invariant solving | ~1,800 |
| 2 | **Pool Core** | Pool state, reserve management, swap execution, LP token accounting | ~2,200 |
| 3 | **Liquidity Management** | Add/remove liquidity, concentrated positions, LP NFTs, range orders | ~1,500 |
| 4 | **Fee Engine** | Dynamic fee based on volatility + imbalance, protocol fee, referral fee | ~800 |
| 5 | **Oracle & TWAP** | On-chain time-weighted average price, manipulation resistance | ~700 |
| 6 | **Router & Periphery** | Multi-hop swaps, optimal routing, quoter, pool factory, registry | ~1,200 |
| 7 | **Governance & Security** | Parameter governance, emergency brake, pause, upgrade patterns | ~800 |
| — | **Tests & Scripts** | Unit, integration, fuzz, invariant tests, deployment scripts | ~2,500 |
| | | **Total** | **~11,500** |

---

## Complete Folder Tree

Every file listed below will be created.

```
hybrid-amm/
│
├── foundry.toml                                  # Foundry config — solc 0.8.24, optimizer 200 runs
├── remappings.txt                                # @openzeppelin/, forge-std/, @solmate/
│
├── docs/
│   ├── ARCHITECTURE.md                           # ← YOU ARE HERE
│   └── CURVE_MATH.md                             # Detailed mathematical derivation of hybrid curve
│
├── src/
│   │
│   ├── interfaces/                               ── INTERFACES ──
│   │   ├── IHybridPool.sol                       # Pool interface — swap, addLiquidity, removeLiquidity
│   │   ├── IHybridCurve.sol                      # Curve math interface — getAmountOut, getSpotPrice
│   │   ├── ILiquidityManager.sol                 # LP management interface
│   │   ├── IFeeEngine.sol                        # Dynamic fee calculation interface
│   │   ├── IOracle.sol                           # TWAP oracle interface
│   │   ├── ISwapRouter.sol                       # Router interface — exactInput, exactOutput
│   │   ├── IPoolFactory.sol                      # Factory interface — createPool, getPool
│   │   └── ISwapCallback.sol                     # Flash swap callback interface
│   │
│   ├── curve/                                    ── SUBSYSTEM 1: CURVE MATH ──
│   │   ├── HybridCurve.sol                       # Core curve: hybrid constant-sum/product with sigmoid blend
│   │   ├── ConstantProductMath.sol                # Pure x*y=k math — getAmountOut, getAmountIn
│   │   ├── ConstantSumMath.sol                    # Pure x+y=k math — getAmountOut, getAmountIn
│   │   ├── SigmoidBlend.sol                       # Sigmoid weight calculation — smooth curve transition
│   │   ├── InvariantCalculator.sol                # Compute k_hybrid from reserves + weight
│   │   ├── SwapMath.sol                           # Full swap math: amountOut given amountIn, fee, curve
│   │   ├── PriceMath.sol                          # Spot price, marginal price, price impact calculation
│   │   └── TickMath.sol                           # Tick ↔ price conversion for concentrated liquidity
│   │
│   ├── pool/                                     ── SUBSYSTEM 2: POOL CORE ──
│   │   ├── HybridPool.sol                        # Main pool contract — swap, flash, observe
│   │   ├── PoolState.sol                         # Reserve tracking, fee growth, protocol fees
│   │   ├── PoolImmutables.sol                    # token0, token1, fee tier, tick spacing (set at deploy)
│   │   ├── SwapExecutor.sol                      # Execute swap: validate → calc → transfer → update state
│   │   ├── FlashLoan.sol                         # Flash loan/swap: borrow → callback → repay+fee
│   │   └── PoolEvents.sol                        # All pool events in one place
│   │
│   ├── liquidity/                                ── SUBSYSTEM 3: LIQUIDITY MANAGEMENT ──
│   │   ├── LiquidityManager.sol                  # Add/remove liquidity — mint/burn LP tokens
│   │   ├── ConcentratedLiquidity.sol              # Tick-based concentrated positions
│   │   ├── PositionManager.sol                   # NFT-based position tracking (ERC-721)
│   │   ├── LPToken.sol                           # Fungible LP token for full-range positions (ERC-20)
│   │   ├── RangeOrder.sol                        # Limit-order-like functionality via single-sided LP
│   │   └── PositionLib.sol                       # Position math — liquidity, fees owed, ticks
│   │
│   ├── fees/                                     ── SUBSYSTEM 4: FEE ENGINE ──
│   │   ├── FeeEngine.sol                         # Dynamic fee: base + volatility premium + imbalance premium
│   │   ├── VolatilityTracker.sol                 # Track price volatility using EMA of price changes
│   │   ├── FeeDistributor.sol                    # Split fees: LPs, protocol treasury, referrer
│   │   └── FeeAccumulator.sol                    # Per-position fee accumulation (global → position)
│   │
│   ├── oracle/                                   ── SUBSYSTEM 5: ORACLE & TWAP ──
│   │   ├── TWAPOracle.sol                        # Cumulative price observations, geometric TWAP
│   │   ├── OracleObservation.sol                 # Ring buffer of (timestamp, priceCumulative) observations
│   │   └── OracleLib.sol                         # TWAP calculation, interpolation, observation management
│   │
│   ├── periphery/                                ── SUBSYSTEM 6: ROUTER & PERIPHERY ──
│   │   ├── SwapRouter.sol                        # Multi-hop swaps: exactInput, exactOutput, with deadline
│   │   ├── Quoter.sol                            # Off-chain quote helper — simulate swap without executing
│   │   ├── PoolFactory.sol                       # CREATE2 pool deployment, fee tier configuration
│   │   ├── PoolRegistry.sol                      # Registry of all pools, lookup by token pair + fee
│   │   ├── Multicall.sol                         # Batch multiple calls in one transaction
│   │   └── SelfPermit.sol                        # EIP-2612 permit integration for gasless approvals
│   │
│   ├── governance/                               ── SUBSYSTEM 7: GOVERNANCE & SECURITY ──
│   │   ├── PoolGovernor.sol                      # Govern curve parameters: α, threshold, fee tiers
│   │   ├── EmergencyBrake.sol                    # Emergency pause — freeze swaps, allow only withdrawals
│   │   ├── ParameterBounds.sol                   # Hardcoded bounds on all tunable parameters
│   │   └── OwnershipManager.sol                  # Two-step ownership transfer, timelock integration
│   │
│   └── libraries/                                ── MATH & UTILITY LIBRARIES ──
│       ├── FixedPointMath.sol                    # Q64.96 and Q128.128 fixed-point math
│       ├── UQ112x112.sol                         # Uniswap V2-style 112-bit fixed point for TWAP
│       ├── SafeCastLib.sol                       # Safe casting between uint sizes
│       ├── TransferHelper.sol                    # Safe ERC-20 transfer/approve wrappers
│       ├── FullMath.sol                          # 512-bit multiplication, mulDiv without overflow
│       ├── BitMath.sol                           # MSB/LSB bit operations for tick bitmap
│       ├── TickBitmap.sol                        # Bitmap for initialized tick tracking
│       ├── SqrtPriceMath.sol                     # Sqrt price ↔ amounts conversion
│       └── LiquidityMath.sol                     # Liquidity delta calculations
│
├── test/
│   │
│   ├── unit/                                     ── UNIT TESTS ──
│   │   ├── HybridCurve.t.sol                     # Curve math: blend weight, invariant, boundary behavior
│   │   ├── ConstantProductMath.t.sol              # Pure x*y=k: known inputs → exact outputs
│   │   ├── ConstantSumMath.t.sol                  # Pure x+y=k: known inputs → exact outputs
│   │   ├── SigmoidBlend.t.sol                     # Sigmoid: balanced→1, imbalanced→0, smooth transition
│   │   ├── SwapMath.t.sol                         # Full swap: amount out with fee, price impact
│   │   ├── HybridPool.t.sol                       # Pool: swap execution, state updates, access control
│   │   ├── LiquidityManager.t.sol                 # Add/remove liquidity, LP token math
│   │   ├── ConcentratedLiquidity.t.sol            # Tick-based positions, in-range/out-of-range
│   │   ├── PositionManager.t.sol                  # NFT minting, burning, transfer
│   │   ├── FeeEngine.t.sol                        # Dynamic fee: volatility impact, imbalance impact
│   │   ├── TWAPOracle.t.sol                       # TWAP: observation storage, query, interpolation
│   │   ├── SwapRouter.t.sol                       # Single-hop, multi-hop, deadline, slippage
│   │   ├── PoolFactory.t.sol                      # Pool creation, duplicate prevention, fee tiers
│   │   ├── FlashLoan.t.sol                        # Flash loan/swap: borrow → repay, fee charged
│   │   ├── RangeOrder.t.sol                       # Single-sided LP as limit order
│   │   └── EmergencyBrake.t.sol                   # Pause/unpause, only-withdraw during emergency
│   │
│   ├── integration/                              ── INTEGRATION TESTS ──
│   │   ├── FullSwapLifecycle.t.sol                # Create pool → add liquidity → swap → collect fees → remove
│   │   ├── CurveTransition.t.sol                  # Verify smooth transition: balanced → imbalanced → rebalance
│   │   ├── MultiPoolRouting.t.sol                 # 3+ pools, multi-hop swap, optimal path
│   │   ├── ArbitrageResistance.t.sol              # Verify no free money at curve transition boundary
│   │   ├── LargeSwapScenarios.t.sol               # Stress test: very large swaps, near-zero reserves
│   │   └── ConcentratedLPLifecycle.t.sol          # Concentrated position: add → swap through range → collect → remove
│   │
│   ├── fuzz/                                     ── FUZZ TESTS ──
│   │   ├── HybridCurveFuzz.t.sol                  # Random reserves → invariant holds, no negative output
│   │   ├── SwapFuzz.t.sol                         # Random swaps → no revert, output ≤ reserve, fee collected
│   │   ├── LiquidityFuzz.t.sol                    # Random add/remove → no stuck tokens, LP math consistent
│   │   └── TWAPFuzz.t.sol                         # Random observations → TWAP within min/max price bounds
│   │
│   ├── invariant/                                ── INVARIANT TESTS ──
│   │   ├── PoolInvariant.t.sol                    # k_hybrid never decreases (only increases from fees)
│   │   ├── ConservationInvariant.t.sol            # Token conservation: no tokens created or destroyed
│   │   ├── handlers/
│   │   │   ├── SwapHandler.sol                    # Actor: random swaps in both directions
│   │   │   ├── LiquidityHandler.sol               # Actor: random add/remove liquidity
│   │   │   └── OracleHandler.sol                  # Actor: advance time, observe TWAP
│   │   └── InvariantBase.t.sol                    # Base setup, ghost variables, assertion helpers
│   │
│   ├── differential/                             ── DIFFERENTIAL TESTS ──
│   │   ├── VsUniswapV2.t.sol                      # Compare our curve vs x*y=k at extreme imbalance
│   │   └── VsConstantSum.t.sol                    # Compare our curve vs x+y=k at perfect balance
│   │
│   └── mocks/                                    ── TEST MOCKS ──
│       ├── MockERC20.sol                          # Mintable ERC-20
│       ├── MockWETH.sol                           # WETH mock for native ETH wrapping
│       ├── MockFlashBorrower.sol                  # Flash loan callback mock
│       ├── MockSwapCallback.sol                   # Swap callback mock for Router testing
│       └── MockOracle.sol                         # Controllable external oracle for price reference
│
├── script/
│   ├── Deploy.s.sol                              # Deploy: Factory → Router → Quoter → first pool
│   ├── CreatePool.s.sol                          # Create a new pool with initial liquidity
│   ├── ConfigureFees.s.sol                       # Set fee tiers and protocol fee
│   └── Benchmark.s.sol                           # Gas benchmarking script for key operations
│
└── README.md                                     # Project overview, curve explanation, build, test
```

---

## Subsystem 1: Curve Math (~1,800 lines)

**Purpose:** The mathematical heart of the AMM. Implements the novel hybrid curve, individual curve components, and all swap/price calculations.

```
  Input: (reserveIn, reserveOut, amountIn)
    │
    ▼
  SigmoidBlend.weight(reserveIn, reserveOut)
    │
    ├── r = min(rIn, rOut) / max(rIn, rOut)       (imbalance ratio)
    ├── w = 1 / (1 + e^(-α * (r - threshold)))    (sigmoid → [0, 1])
    │
    ▼
  HybridCurve.getAmountOut(rIn, rOut, amountIn, w)
    │
    ├── amountOutSum = ConstantSumMath.getAmountOut(amountIn)       → amountIn (1:1)
    ├── amountOutProduct = ConstantProductMath.getAmountOut(rIn, rOut, amountIn)  → rOut*amountIn/(rIn+amountIn)
    │
    ├── amountOut = w * amountOutSum + (1 - w) * amountOutProduct
    │
    ▼
  SwapMath.computeSwap(amountIn, amountOut, fee)
    │
    ├── feeAmount = amountIn * dynamicFee / 1e6
    ├── amountInAfterFee = amountIn - feeAmount
    ├── finalAmountOut = recalculate with amountInAfterFee
    │
    ▼
  Output: (amountOut, feeAmount, newReserveIn, newReserveOut)
```

### Files

| File | Lines | What It Does |
|------|-------|-------------|
| `HybridCurve.sol` | ~400 | Core curve contract. `getAmountOut(reserveIn, reserveOut, amountIn) → (amountOut, newWeight)`. `getAmountIn(reserveIn, reserveOut, amountOut) → amountIn` (exact output). `computeInvariant(reserve0, reserve1, weight) → k`. `verifyInvariant(r0, r1, k, w) → bool`. Configurable: `alpha` (sigmoid steepness), `threshold` (transition point). Uses FixedPointMath for precision |
| `ConstantProductMath.sol` | ~200 | Pure `x*y=k` math. `getAmountOut(rIn, rOut, amountIn) → amountOut = rOut * amountIn / (rIn + amountIn)`. `getAmountIn(rIn, rOut, amountOut) → amountIn`. `computeK(r0, r1) → k`. `getSpotPrice(r0, r1) → price`. Uses FullMath for 512-bit intermediate to avoid overflow |
| `ConstantSumMath.sol` | ~150 | Pure `x+y=k` math. `getAmountOut(amountIn) → amountIn` (1:1 swap). `getAmountIn(amountOut) → amountOut`. `computeK(r0, r1) → r0 + r1`. Guards: `amountOut ≤ reserveOut` (can drain). This guard is why we blend away from constant-sum when imbalanced |
| `SigmoidBlend.sol` | ~250 | `calculateWeight(reserve0, reserve1) → w (Q64.96 fixed point)`. Implements: `w = 1e18 / (1e18 + exp(-alpha * (ratio - threshold) * PRECISION))`. `exp()` implemented via Taylor series (6 terms, < 0.001% error for our input range). `alpha` default = 10, `threshold` default = 0.8. Higher alpha = sharper transition |
| `InvariantCalculator.sol` | ~200 | `computeHybridK(r0, r1, w) → k = w * (r0 + r1) + (1-w) * (r0 * r1 / 1e18)`. `validateSwap(r0Before, r1Before, r0After, r1After, w) → bool` — ensures k_after ≥ k_before (invariant never decreases). Handles precision loss by allowing 1 wei tolerance |
| `SwapMath.sol` | ~250 | Full swap calculation including fees and curve. `computeSwapStep(rIn, rOut, amountIn, feeBps) → (amountOut, feeAmount, newRIn, newROut)`. Handles: exact-input and exact-output modes. Accounts for fee before or after curve application. Returns all intermediate values for event emission |
| `PriceMath.sol` | ~200 | `getSpotPrice(r0, r1, w) → price`. Marginal price at current reserves. `getPriceImpact(r0, r1, amountIn, w) → impactBps`. `getEffectivePrice(amountIn, amountOut) → price`. Uses derivative of hybrid curve formula for precise spot price |
| `TickMath.sol` | ~200 | `getSqrtRatioAtTick(tick) → sqrtPriceX96`. `getTickAtSqrtRatio(sqrtPriceX96) → tick`. Tick spacing: 1, 10, 60, 200. Min/max tick constants. Compatible with concentrated liquidity positioning |

### Key Design Decisions
- **Sigmoid blend** — smooth, differentiable transition avoids arbitrage at boundary (unlike piecewise curves)
- **Taylor series exp()** — on-chain exponential function with bounded error, no external dependency
- **Q64.96 fixed point** — same as Uniswap V3, proven precision for price math
- **Invariant verification** — every swap verifies k_after ≥ k_before, catching any math error

---

## Subsystem 2: Pool Core (~2,200 lines)

**Purpose:** Pool state management, swap execution, flash loans. The pool is the central contract that holds reserves and executes trades.

```
  Swap Call
      │
      ▼
  SwapExecutor.execute()
      │
      ├── 1. Validate (deadline, amounts, paused?)
      ├── 2. Calculate fee (FeeEngine)
      ├── 3. Calculate output (HybridCurve)
      ├── 4. Transfer tokenIn from sender
      ├── 5. Transfer tokenOut to recipient
      ├── 6. Update reserves (PoolState)
      ├── 7. Update TWAP (TWAPOracle)
      ├── 8. Update fee accumulators
      └── 9. Emit Swap event
```

### Files

| File | Lines | What It Does |
|------|-------|-------------|
| `HybridPool.sol` | ~700 | Main pool contract. `swap(zeroForOne, amountSpecified, sqrtPriceLimitX96, data) → (amount0, amount1)`. `flash(recipient, amount0, amount1, data)` — flash loan. `observe(secondsAgos) → (tickCumulatives, secondsPerLiquidityCumulativeX128s)` — TWAP queries. `slot0` — packed state (sqrtPriceX96, tick, observationIndex, feeProtocol). Callback pattern: transfers first, then calls `ISwapCallback.swapCallback()` on msg.sender |
| `PoolState.sol` | ~400 | Reserve management. `reserve0`, `reserve1` — current pool balances. `liquidity` — active concentrated liquidity. `feeGrowthGlobal0X128`, `feeGrowthGlobal1X128` — cumulative fees per unit liquidity. `protocolFees` — accumulated protocol fees. `update(amount0, amount1)` — post-swap reserve update. `collectProtocolFees(recipient)` |
| `PoolImmutables.sol` | ~150 | Set-once values: `token0`, `token1` (sorted), `feeTier`, `tickSpacing`, `curveAlpha`, `curveThreshold`, `maxLiquidityPerTick`. Stored as immutables for gas efficiency. `factory` address for auth |
| `SwapExecutor.sol` | ~500 | Core swap logic. Handles both `exactInput` and `exactOutput`. Loops through ticks for concentrated liquidity (similar to Uniswap V3 swap loop). At each step: calculate max swap within current tick range → apply hybrid curve → cross tick if needed → accumulate fees. `_computeSwapStep()` — single step within tick range. Checks slippage protection via `sqrtPriceLimitX96` |
| `FlashLoan.sol` | ~250 | `flash(recipient, amount0, amount1, data)`. Transfers requested amounts → calls `IFlashCallback.flashCallback(fee0, fee1, data)` → verifies repayment (balance after ≥ balance before + fee). Fee = swap fee tier. No collateral required (must repay in same tx). Emits `Flash(sender, recipient, amount0, amount1, paid0, paid1)` |
| `PoolEvents.sol` | ~100 | All events: `Swap(sender, recipient, amount0, amount1, sqrtPriceX96, liquidity, tick)`, `Mint(sender, owner, tickLower, tickUpper, amount, amount0, amount1)`, `Burn(owner, tickLower, tickUpper, amount, amount0, amount1)`, `Collect(owner, recipient, tickLower, tickUpper, amount0, amount1)`, `Flash(...)`, `ObservationWritten(...)` |

### Key Design Decisions
- **Callback pattern** — tokens transferred before callback, caller must ensure tokens arrive (same as Uni V3 — prevents reentrancy issues, enables flash swaps)
- **Slot0 packing** — critical state packed into single storage slot for single SLOAD
- **Tick-based concentrated liquidity** — capital efficiency, but our hybrid curve modifies the math at each step

---

## Subsystem 3: Liquidity Management (~1,500 lines)

**Purpose:** Handle LP operations — adding/removing liquidity, concentrated (tick-range) positions represented as NFTs, and range orders (limit-order emulation).

```
  Full-Range LP:    LPToken (ERC-20) ──▶ proportional share of entire pool
  Concentrated LP:  PositionManager (ERC-721) ──▶ liquidity in [tickLower, tickUpper]
  Range Order:      Single-sided LP at specific tick range ──▶ acts like limit order
```

### Files

| File | Lines | What It Does |
|------|-------|-------------|
| `LiquidityManager.sol` | ~400 | `addLiquidity(token0, token1, amount0Desired, amount1Desired, amount0Min, amount1Min, recipient, deadline) → (amount0, amount1, liquidity)`. `removeLiquidity(tokenId, liquidity, amount0Min, amount1Min, deadline) → (amount0, amount1)`. Handles both full-range and concentrated positions. Calculates optimal token ratio. Refunds excess tokens |
| `ConcentratedLiquidity.sol` | ~350 | Tick-based position management. `mint(tickLower, tickUpper, liquidityAmount)` — add liquidity in range. `burn(tickLower, tickUpper, liquidityAmount)` — remove. `crossTick(tick)` — called during swap when price crosses initialized tick. Updates `tickInfo`: `liquidityGross`, `liquidityNet`, `feeGrowthOutside`. Uses TickBitmap for efficient next-tick lookup |
| `PositionManager.sol` | ~300 | ERC-721 NFT for concentrated positions. Each NFT represents `{pool, tickLower, tickUpper, liquidity, feeGrowthInside0LastX128, feeGrowthInside1LastX128, tokensOwed0, tokensOwed1}`. `mint()` — create NFT + add liquidity. `increaseLiquidity()` — add to existing. `decreaseLiquidity()` — partial remove. `collect()` — claim accumulated fees + withdrawn tokens |
| `LPToken.sol` | ~200 | ERC-20 fungible LP token for full-range positions. `mint(to, amount)` — on addLiquidity. `burn(from, amount)` — on removeLiquidity. Total supply tracks total full-range liquidity. Simple proportional math: shares = amount * totalSupply / totalLiquidity |
| `RangeOrder.sol` | ~150 | Limit-order emulation. `placeRangeOrder(tickLower, tickUpper, zeroForOne, amount) → orderId`. Creates single-sided LP position. When price crosses the range, the position converts from tokenA to tokenB. `claimOrder(orderId) → amount`. `cancelOrder(orderId)`. Only works with single-tick-spacing ranges |
| `PositionLib.sol` | ~100 | Pure math library for position calculations. `getFeeGrowthInside(tickLower, tickUpper, tickCurrent, feeGrowthGlobal, tickInfo) → (feeGrowthInside0, feeGrowthInside1)`. `getTokensOwed(feeGrowthInsideDelta, liquidity) → tokensOwed` |

### Key Design Decisions
- **Dual LP model** — full-range (ERC-20, simple) + concentrated (ERC-721, capital efficient)
- **Range orders** — natural extension of concentrated LP, bridges to order book mental model
- **Fee-on-collect** — fees accumulate in position, only realized when `collect()` is called (gas-efficient)

---

## Subsystem 4: Fee Engine (~800 lines)

**Purpose:** Dynamic fee calculation based on market conditions. Higher fees during volatility (compensates LPs for impermanent loss) and during pool imbalance (discourages one-sided draining).

```
  Dynamic Fee = baseFee + volatilityPremium + imbalancePremium

  baseFee:           Fixed (e.g., 30 BPS = 0.3%)
  volatilityPremium: EMA of |price_change| * volMultiplier
  imbalancePremium:  (1 - imbalanceRatio)^2 * imbalanceMultiplier
```

### Files

| File | Lines | What It Does |
|------|-------|-------------|
| `FeeEngine.sol` | ~300 | `getDynamicFee(reserve0, reserve1, lastPrice, currentPrice) → feeBps`. Combines: `baseFee` (configurable per pool, 1-10000 BPS), `volatilityPremium` (from VolatilityTracker), `imbalancePremium` (quadratic on imbalance ratio). Capped at `maxFee` (500 BPS default). Floor at `minFee` (1 BPS). Returns fee in BPS (1 BPS = 0.01%) |
| `VolatilityTracker.sol` | ~200 | Tracks rolling volatility using exponential moving average. `update(currentPrice)` — records price change. `getVolatility() → volBps` — current estimated volatility. EMA decay: `vol = alpha * |priceChange| + (1-alpha) * prevVol`. `alpha` = 0.1 (slow decay). Window effectively ≈ last 10 swaps. Stored as single packed slot |
| `FeeDistributor.sol` | ~150 | Splits collected fees. `protocolFeePortion` (governance-set, 0-50% of LP fees). `referralFeePortion` (optional, 0-10%). Remaining goes to LPs via fee growth accumulators. `collectProtocolFees(token0, token1, recipient)` — governance-callable. `setProtocolFee(portion)` — timelock-protected |
| `FeeAccumulator.sol` | ~150 | Per-position fee tracking. `feeGrowthGlobal0X128`, `feeGrowthGlobal1X128` — cumulative fees per unit liquidity (Q128.128). On each swap: `feeGrowthGlobal += feeAmount * 2^128 / totalLiquidity`. Position tracks `feeGrowthInsideLast`, difference = fees owed to position |

### Key Design Decisions
- **Dynamic fees** — unlike Uniswap's static tiers, our fees respond to market conditions
- **Volatility premium** compensates LPs during high-vol periods (addresses impermanent loss)
- **Imbalance premium** creates negative feedback loop — draining one side gets progressively expensive
- **Q128.128 accumulation** — same precision model as Uniswap V3, proven at scale

---

## Subsystem 5: Oracle & TWAP (~700 lines)

**Purpose:** On-chain time-weighted average price oracle. Manipulation-resistant, queryable for any time window.

### Files

| File | Lines | What It Does |
|------|-------|-------------|
| `TWAPOracle.sol` | ~300 | Ring buffer of observations. `observe(secondsAgos[]) → (tickCumulatives[], secondsPerLiquidityCumulatives[])`. `write(tick, liquidity)` — called on every swap. `increaseObservationCardinalityNext(cardinality)` — grow ring buffer. Default cardinality: 10. Max: 65535. Each observation: `{blockTimestamp(32), tickCumulative(56), secondsPerLiquidityCumX128(160), initialized(8)}` = 1 slot |
| `OracleObservation.sol` | ~200 | Observation struct and ring buffer logic. `transform(last, blockTimestamp, tick, liquidity) → Observation`. `initialize(time) → Observation[]`. `grow(self, current, next) → Observation[]`. Binary search for historical observations: `binarySearch(observations, target, tick, cardinality)` |
| `OracleLib.sol` | ~200 | TWAP calculation. `consult(pool, period) → (arithmeticMeanTick, harmonicMeanLiquidity)`. Geometric TWAP: `price = 1.0001^arithmeticMeanTick`. `getQuoteAtTick(tick, baseAmount, baseToken, quoteToken) → quoteAmount`. Time interpolation for observations between stored points |

### Key Design Decisions
- **Ring buffer** — fixed-size, O(1) write, O(log n) historical query via binary search
- **Tick-based accumulation** — stores log(price) cumulatives, geometric mean is more manipulation-resistant than arithmetic
- **Lazy initialization** — observation array grows on demand, not at pool creation

---

## Subsystem 6: Router & Periphery (~1,200 lines)

### Files

| File | Lines | What It Does |
|------|-------|-------------|
| `SwapRouter.sol` | ~350 | `exactInputSingle(params) → amountOut`. `exactInput(params) → amountOut` — multi-hop via encoded path. `exactOutputSingle(params) → amountIn`. `exactOutput(params) → amountIn`. Params include: `tokenIn, tokenOut, fee, recipient, deadline, amountIn/Out, sqrtPriceLimitX96`. Path encoding: `abi.encodePacked(token0, fee, token1, fee, token2)`. Deadline check, slippage check |
| `Quoter.sol` | ~250 | Off-chain simulation. `quoteExactInputSingle(tokenIn, tokenOut, fee, amountIn) → amountOut`. `quoteExactInput(path, amountIn) → amountOut`. `quoteExactOutputSingle(...)`. Uses `try/catch` on pool swap (reverts after calculation to avoid state change). Returns: amountOut, sqrtPriceX96After, tickAfter, gasEstimate |
| `PoolFactory.sol` | ~250 | `createPool(token0, token1, feeTier, alpha, threshold) → pool`. CREATE2 deployment for deterministic addresses. `getPool(token0, token1, feeTier) → address`. Fee tiers: `{100, 500, 3000, 10000}` BPS. `enableFeeTier(fee, tickSpacing)`. Prevents duplicate pools. Emits `PoolCreated(token0, token1, fee, tickSpacing, pool)`. Owner can set default curve parameters |
| `PoolRegistry.sol` | ~150 | `registerPool(pool)`, `getAllPools()`, `getPoolsByToken(token)`, `getPoolByPair(token0, token1, fee)`. Indexed for frontend discovery. Emits registration events |
| `Multicall.sol` | ~100 | `multicall(bytes[] calldata data) → bytes[] results`. Execute multiple calls in single transaction. `payable` to support ETH wrapping. Each subcall uses `delegatecall`. Propagates revert reasons |
| `SelfPermit.sol` | ~100 | `selfPermit(token, value, deadline, v, r, s)`. Wraps EIP-2612 `permit()` call. Allows gasless approval + swap in single transaction. `selfPermitIfNecessary()` — only permits if allowance insufficient |

---

## Subsystem 7: Governance & Security (~800 lines)

### Files

| File | Lines | What It Does |
|------|-------|-------------|
| `PoolGovernor.sol` | ~300 | Governs tunable parameters per pool. `setCurveParameters(pool, alpha, threshold)` — change curve shape (timelock-protected). `setFeeParameters(pool, baseFee, minFee, maxFee, volMultiplier)` — adjust fee model. `setProtocolFee(pool, fee)` — protocol revenue share. All changes go through timelock. Emits `ParameterUpdated(pool, param, oldValue, newValue)` |
| `EmergencyBrake.sol` | ~200 | Guardian-triggered emergency stop. `pause(pool)` — stops swaps, allows only liquidity withdrawal. `pauseAll()` — factory-wide pause. `unpause(pool)` — resume. `isPaused(pool) → bool`. Auto-unpause after `maxPauseDuration` (7 days default). Only guardian or factory owner can trigger |
| `ParameterBounds.sol` | ~150 | Hardcoded bounds that governance CANNOT exceed. `MIN_ALPHA = 1`, `MAX_ALPHA = 50`. `MIN_THRESHOLD = 0.5`, `MAX_THRESHOLD = 0.99`. `MIN_FEE = 1 BPS`, `MAX_FEE = 500 BPS`. `MAX_PROTOCOL_FEE = 50%`. `validate(param, value) → bool`. Called by PoolGovernor before any update |
| `OwnershipManager.sol` | ~150 | Two-step ownership transfer: `proposeNewOwner(addr)` → `acceptOwnership()`. `transferDelay` (48h default). `renounceOwnership()` with 7-day delay. Emits `OwnershipTransferProposed`, `OwnershipTransferred` |

---

## Libraries (~1,200 lines)

| File | Lines | What It Does |
|------|-------|-------------|
| `FixedPointMath.sol` | ~200 | Q64.96 operations: `mulQ96`, `divQ96`, `toQ96`, `fromQ96`. Q128.128 for fee accumulators. `mulDiv(a, b, denominator)` — full 512-bit precision intermediate |
| `UQ112x112.sol` | ~80 | 112-bit unsigned fixed point. `encode(uint112) → uint224`. `uqdiv(uint224, uint112) → uint224`. Used by TWAP accumulation for Uniswap V2 compatibility |
| `SafeCastLib.sol` | ~80 | `toUint160(uint256)`, `toUint128(uint256)`, `toInt256(uint256)`, `toInt128(int256)`. Custom errors on overflow |
| `TransferHelper.sol` | ~100 | `safeTransfer(token, to, amount)`, `safeTransferFrom(token, from, to, amount)`, `safeApprove(token, spender, amount)`. Handles non-standard ERC-20s (missing return value). Uses low-level `call` |
| `FullMath.sol` | ~200 | `mulDiv(a, b, denominator) → result`. 512-bit intermediate via assembly. `mulDivRoundingUp(a, b, denominator)`. Prevents phantom overflow. Critical for price and liquidity math |
| `BitMath.sol` | ~100 | `mostSignificantBit(uint256) → uint8`. `leastSignificantBit(uint256) → uint8`. De Bruijn sequence implementation. Used by TickBitmap |
| `TickBitmap.sol` | ~150 | Bitmap tracking which ticks have liquidity. `flipTick(tick, tickSpacing)`. `nextInitializedTickWithinOneWord(tick, tickSpacing, lte) → (next, initialized)`. 256-bit words, each bit = one tick. Enables efficient next-tick search during swaps |
| `SqrtPriceMath.sol` | ~200 | `getNextSqrtPriceFromInput(sqrtPriceX96, liquidity, amountIn, zeroForOne) → sqrtPriceNextX96`. `getAmount0Delta(sqrtRatioAX96, sqrtRatioBX96, liquidity, roundUp)`. `getAmount1Delta(...)`. Core math for tick-based swap steps |
| `LiquidityMath.sol` | ~80 | `addDelta(x, y) → z`. Safe signed liquidity delta addition. Used when crossing ticks to add/remove active liquidity |

---

## Test Suite (~2,500 lines)

### Unit Tests (~1,200 lines)

| File | Tests | What It Verifies |
|------|-------|-----------------|
| `HybridCurve.t.sol` | 20+ | Balanced pool → weight ≈ 1 → constant-sum behavior. Imbalanced pool → weight ≈ 0 → constant-product behavior. Transition is smooth (no jumps). Invariant k holds after swap |
| `SigmoidBlend.t.sol` | 10+ | Known inputs → exact weights. Boundary: ratio=1.0 → w=max, ratio=0.0 → w=min. Monotonically decreasing with imbalance |
| `SwapMath.t.sol` | 15+ | Known swap amounts. Fee deducted correctly. Output never exceeds reserve. Exact-output mode |
| `HybridPool.t.sol` | 20+ | Swap in both directions. Reserves update correctly. Events emitted. Reentrancy protection. Deadline check. Slippage protection |
| `FeeEngine.t.sol` | 12+ | Base fee only (no vol). High volatility → higher fee. High imbalance → higher fee. Fee within [min, max] bounds |
| `TWAPOracle.t.sol` | 10+ | Single observation. Multiple observations. Time-weighted query. Binary search accuracy. Cardinality growth |

### Integration Tests (~600 lines)

| File | Tests | What It Verifies |
|------|-------|-----------------|
| `FullSwapLifecycle.t.sol` | 5+ | Create pool → add full-range LP → add concentrated LP → execute swaps → fees accrue → remove LP → all tokens accounted |
| `CurveTransition.t.sol` | 5+ | Start balanced → large swap → check curve shifted toward constant-product → rebalance swap → check curve shifts back. Verify no arbitrage profit at transition boundary |
| `ArbitrageResistance.t.sol` | 3+ | Attempt circular swap (A→B→A) — verify always loses money (fees). No free money at curve transition point. Sandwich attack profitability bounded by fee |

### Fuzz Tests (~400 lines)

| File | What It Fuzz Tests |
|------|-------------------|
| `HybridCurveFuzz.t.sol` | Random (r0, r1, amountIn) → output > 0, output < reserveOut, invariant holds |
| `SwapFuzz.t.sol` | Random swaps → no revert, reserves balance, fee collected ≥ 0 |
| `LiquidityFuzz.t.sol` | Random add/remove → no stuck tokens, LP shares consistent, reserves ≥ 0 |

### Invariant Tests (~300 lines)

| Invariant | Description |
|-----------|-------------|
| `k_hybrid never decreases` | After every swap, k_after ≥ k_before (fees add to invariant) |
| `token conservation` | sum(all balances) = constant (no tokens created/destroyed) |
| `fee growth monotonic` | feeGrowthGlobal never decreases |
| `TWAP accumulator monotonic` | tickCumulative increases with time |

### Differential Tests (~200 lines)

Compare our hybrid curve against reference implementations:
- At extreme imbalance (r → 0): behavior converges to constant-product (verify < 1% deviation)
- At perfect balance (r = 1): behavior converges to constant-sum (verify < 1% deviation)

---

## Deployment Scripts

| File | What It Does |
|------|-------------|
| `Deploy.s.sol` | Deploy: PoolFactory → SwapRouter → Quoter → PoolRegistry → PoolGovernor → EmergencyBrake. Wire permissions |
| `CreatePool.s.sol` | Create first pool: WETH/USDC with 30 BPS fee. Add initial liquidity ($100k equivalent). Verify pool state |
| `ConfigureFees.s.sol` | Set fee tiers, protocol fee, curve parameters per pool |
| `Benchmark.s.sol` | Gas benchmarks: swap (single-hop), swap (multi-hop), addLiquidity, removeLiquidity, flash loan. Print report |

---

## Line Count Estimate

| Category | Files | Lines |
|----------|-------|-------|
| **Interfaces** (src/interfaces/) | 8 | ~500 |
| **Curve Math** (src/curve/) | 8 | ~1,850 |
| **Pool Core** (src/pool/) | 6 | ~2,100 |
| **Liquidity** (src/liquidity/) | 6 | ~1,500 |
| **Fees** (src/fees/) | 4 | ~800 |
| **Oracle** (src/oracle/) | 3 | ~700 |
| **Periphery** (src/periphery/) | 6 | ~1,200 |
| **Governance** (src/governance/) | 4 | ~800 |
| **Libraries** (src/libraries/) | 9 | ~1,200 |
| **Unit Tests** (test/unit/) | 16 | ~1,200 |
| **Integration Tests** (test/integration/) | 6 | ~600 |
| **Fuzz Tests** (test/fuzz/) | 4 | ~400 |
| **Invariant Tests** (test/invariant/) | 5 | ~300 |
| **Differential Tests** (test/differential/) | 2 | ~200 |
| **Mocks** (test/mocks/) | 5 | ~400 |
| **Scripts** (script/) | 4 | ~400 |
| **Config** (foundry.toml, remappings) | 2 | ~50 |
| **Total** | **98 files** | **~11,500** |

---

## Build & Run

```bash
# Install Foundry
curl -L https://foundry.paradigm.xyz | bash
foundryup

# Install dependencies
forge install OpenZeppelin/openzeppelin-contracts
forge install transmissions11/solmate
forge install foundry-rs/forge-std

# Build
forge build

# Run all tests
forge test

# Run with verbosity (see traces)
forge test -vvvv

# Run specific test
forge test --match-path test/unit/HybridCurve.t.sol

# Run fuzz tests with more iterations
forge test --match-path test/fuzz/ --fuzz-runs 50000

# Run invariant tests
forge test --match-path test/invariant/

# Differential tests
forge test --match-path test/differential/

# Gas report
forge test --gas-report

# Gas snapshot (save for comparison)
forge snapshot

# Deploy to local anvil
anvil &
forge script script/Deploy.s.sol --rpc-url http://localhost:8545 --broadcast

# Coverage
forge coverage
```

---

## Interview Talking Points

| Topic | Key Points |
|-------|-----------|
| **Novel Curve Design** | "Why hybrid?" — Constant-product wastes capital at equilibrium, constant-sum can be drained. Our sigmoid blend gives low slippage when balanced (like an order book) and safety when imbalanced (like Uniswap). The sigmoid ensures no arbitrage at the transition boundary |
| **Order Book → AMM Bridge** | "You come from order books — how does this compare?" — Range orders emulate limit orders. Concentrated liquidity is like placing quotes at specific price levels. The hybrid curve acts as a programmable market maker that adjusts its spread based on inventory (just like a real market maker) |
| **Capital Efficiency** | Concentrated liquidity + hybrid curve = best of both worlds. Near the peg, LPs get constant-sum returns (minimal slippage = minimal impermanent loss). Away from peg, constant-product protects against drain |
| **Dynamic Fees** | "How do fees work?" — Base fee + volatility premium (EMA of price changes) + imbalance premium (quadratic). LPs are compensated more during risky conditions. This is theoretically optimal — Milionis et al. 2022 proves dynamic fees can minimize LP losses |
| **Math Precision** | Q64.96 fixed point (same as Uni V3). FullMath for 512-bit intermediates. Taylor series exp() for on-chain sigmoid. Invariant verification after every swap. Fuzz-tested to 50k iterations |
| **Gas Optimization** | Slot0 packing (single SLOAD for critical state). Tick bitmap for O(1) next-tick lookup. Immutables for pool configuration. Ring buffer TWAP with binary search. Assembly in FullMath/BitMath hot paths |
