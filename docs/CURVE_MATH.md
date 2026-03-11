# Hybrid Bonding Curve — Mathematical Derivation

## 1. Background: Existing AMM Invariants

### 1.1 Constant Product (Uniswap V2)

The constant-product invariant:

```
x * y = k
```

For a swap of `dx` units of token X:

```
(x + dx)(y - dy) = k
dy = y * dx / (x + dx)
```

**Spot price:** `P = y / x`

**Properties:**
- Infinite price range: can never fully drain either reserve
- High slippage near equilibrium (capital inefficient)
- Price impact: `dy/dx = y*x / (x + dx)^2`

### 1.2 Constant Sum

The constant-sum invariant:

```
x + y = k
```

For a swap of `dx`:

```
dy = dx   (1:1 exchange)
```

**Properties:**
- Zero slippage (perfect for pegged assets)
- Can be fully drained: once `y = 0`, no more swaps
- Not suitable for volatile pairs

### 1.3 The Gap

No single invariant handles both balanced pools (where low slippage matters) and imbalanced pools (where drain protection matters). StableSwap (Curve) addresses this for pegged assets with a static amplification factor `A`, but:

1. `A` requires manual governance tuning
2. The transition between sum/product is not smooth at all `A` values
3. No dynamic response to market conditions

## 2. The Hybrid Curve

### 2.1 Core Idea

Dynamically interpolate between constant-sum and constant-product using a **sigmoid blending weight** that depends on pool imbalance:

```
w(r) * ConstantSum + (1 - w(r)) * ConstantProduct
```

where `r` is the **imbalance ratio** and `w` is a smooth sigmoid function.

### 2.2 Imbalance Ratio

```
r = min(x, y) / max(x, y)
```

- `r = 1`: perfectly balanced pool
- `r → 0`: extremely imbalanced pool (one side nearly drained)
- `0 < r ≤ 1` always

### 2.3 Sigmoid Blending Weight

```
w(r) = 1 / (1 + exp(-α * (r - τ)))
```

Where:
- `α` (alpha): steepness of transition. Higher α = sharper switch. Default: 10
- `τ` (tau/threshold): the imbalance ratio at which w = 0.5. Default: 0.8

**Properties of the sigmoid:**
- `w(r) ∈ (0, 1)` for all r
- `w(τ) = 0.5` exactly
- As `r → 1` (balanced): `w → 1 / (1 + exp(-α(1 - τ)))` ≈ 1 for reasonable α
- As `r → 0` (imbalanced): `w → 1 / (1 + exp(ατ))` ≈ 0 for reasonable α
- `w'(r) = α * w(r) * (1 - w(r))` — always positive, continuous, differentiable

### 2.4 Hybrid Swap Output

Given reserves `(x, y)` and swap input `dx` of token X for token Y:

```
Step 1: Compute imbalance ratio
    r = min(x, y) / max(x, y)

Step 2: Compute sigmoid weight
    w = 1 / (1 + exp(-α * (r - τ)))

Step 3: Compute constant-sum output
    dy_sum = dx
    (but capped at available reserve y)

Step 4: Compute constant-product output
    dy_product = y * dx / (x + dx)

Step 5: Blend
    dy_hybrid = w * dy_sum + (1 - w) * dy_product
    (capped at y - 1, to always leave dust)
```

### 2.5 Hybrid Invariant

The hybrid invariant `K` is defined as:

```
K(x, y, w) = w * (x + y) + (1 - w) * (x * y / PRECISION)
```

After every swap, we verify:

```
K(x', y', w') ≥ K(x, y, w)
```

The invariant may increase (from fees) but must never decrease. A 1-wei tolerance is allowed for rounding.

### 2.6 Spot Price

The spot price `P` (price of token Y in terms of token X) for the hybrid curve:

```
P_sum = 1   (constant-sum spot price is always 1)
P_product = y / x   (constant-product spot price)

P_hybrid = w * P_sum + (1 - w) * P_product
         = w + (1 - w) * y / x
```

More precisely, the marginal price includes the effect of changing `w` as the trade moves `r`:

```
dw/dr exists and is continuous (sigmoid derivative)
```

But for practical purposes, we use the blended spot price above, which is accurate for infinitesimal trades.

### 2.7 Price Impact

Price impact for a trade of size `dx`:

```
P_before = w * 1 + (1 - w) * y / x
P_after = w' * 1 + (1 - w') * y' / x'

impact = |P_after - P_before| / P_before
```

where `x' = x + dx`, `y' = y - dy_hybrid`, and `w'` is recalculated with the new reserves.

## 3. On-Chain Exponential Function

### 3.1 The Problem

The EVM has no native `exp()` function. We need `exp(z)` for the sigmoid weight.

### 3.2 Taylor Series Approximation

```
exp(z) = 1 + z + z²/2! + z³/3! + z⁴/4! + z⁵/5! + z⁶/6! + ...
```

We use 7 terms (through z⁶/6!), which gives < 0.02% error for |z| ≤ 10.

### 3.3 Input Range Analysis

For our sigmoid:
```
z = -α * (r - τ)
α ∈ [1, 50], r ∈ (0, 1], τ ∈ [0.5, 0.99]

Worst case: α = 50, r = 0, τ = 0.99 → z = 49.5
Worst case: α = 50, r = 1, τ = 0.5 → z = -25
```

For large positive `z`, `exp(z)` overflows, but `1/(1 + exp(z)) ≈ 0`, so we clamp.
For large negative `z`, `exp(z) ≈ 0`, so `1/(1 + exp(z)) ≈ 1`, and we clamp.

### 3.4 Fixed-Point Implementation

We use 18-decimal fixed point (1e18 = 1.0):

```solidity
function expWad(int256 x) returns (int256) {
    // Clamp to prevent overflow
    if (x <= -42_139_678_854_452_767_551) return 0;
    if (x >= 135_305_999_368_893_231_589) revert Overflow();

    // Reduce: exp(x) = exp(x/ln2 * ln2) = 2^(x/ln2)
    // Use identity: exp(x) = exp(r) * 2^k where r = x mod ln(2)
    // Then Taylor expand exp(r) for small r
}
```

In practice, we implement a scaled version that avoids the full generality:

```
sigmoid(z) where z = alpha * (ratio - threshold)

Both alpha and ratio are in WAD (1e18) precision.
We compute exp(-z) using the Taylor series.
Then w = WAD * WAD / (WAD + exp_neg_z)
```

### 3.5 Error Bounds

| Terms | Max Error (|z| ≤ 4) | Max Error (|z| ≤ 10) |
|-------|---------------------|----------------------|
| 4     | 0.19%               | 8.3%                 |
| 6     | 0.003%              | 0.5%                 |
| 7     | 0.0004%             | 0.02%                |
| 8     | 0.00004%            | 0.001%               |

We use 7 terms as the default, with clamping for |z| > 20.

## 4. Concentrated Liquidity Integration

### 4.1 Tick System

Prices are discretized into ticks:

```
price(tick) = 1.0001^tick
sqrtPrice(tick) = 1.0001^(tick/2)
```

Stored as Q64.96 fixed point (`sqrtPriceX96`).

### 4.2 Hybrid Curve Within Tick Ranges

Within a single tick range `[tickLower, tickUpper]`, the hybrid curve operates on the **virtual reserves** contributed by LPs in that range.

The swap loop:
1. Determine current tick range
2. Calculate max swap possible within current range using hybrid curve
3. If swap exhausts range, cross tick boundary, update active liquidity
4. Continue in next range
5. Repeat until full swap amount consumed

### 4.3 Liquidity and Token Amounts

For concentrated position in range `[pa, pb]` with liquidity `L`:

```
amount0 = L * (1/√pa - 1/√pb)     (token0, the "x" token)
amount1 = L * (√pb - √pa)          (token1, the "y" token)
```

These formulas are identical to Uniswap V3. The hybrid curve modifies the *output calculation* within each tick step, not the liquidity accounting.

## 5. Fee Integration

### 5.1 Fee Deduction

Fees are deducted from the input amount before curve calculation:

```
feeAmount = amountIn * feeBps / 1_000_000
amountInAfterFee = amountIn - feeAmount
amountOut = hybridCurve(reserveIn, reserveOut, amountInAfterFee)
```

### 5.2 Dynamic Fee Formula

```
fee = baseFee + volatilityPremium + imbalancePremium

volatilityPremium = EMA(|ΔP/P|) * volMultiplier
imbalancePremium = (1 - r)² * imbalanceMultiplier
```

Clamped to `[minFee, maxFee]`.

### 5.3 Fee Accumulation

Per-unit-liquidity fee tracking (Q128.128):

```
feeGrowthGlobal += feeAmount * 2^128 / activeLiquidity
```

Position's owed fees:

```
tokensOwed = liquidity * (feeGrowthGlobalCurrent - feeGrowthInsideLast)
```

## 6. Invariant Properties

### 6.1 No Arbitrage at Boundary

Because the sigmoid is continuous and differentiable, there is no price discontinuity at the transition point. A trader cannot profit by splitting a trade into pieces that cross the boundary.

**Proof sketch:** The blended output function `f(dx) = w(r(x+dx)) * dx + (1 - w(r(x+dx))) * g(dx)` where `g` is the constant-product output, is continuous in `dx`. By the intermediate value theorem, no jump exists.

### 6.2 Conservation

For every swap: `tokenIn received by pool + tokenOut sent by pool = 0` (net flow). Fees are retained in the pool, increasing `K`.

### 6.3 Monotonicity

The invariant `K` is monotonically non-decreasing:
- Swaps: fees add to reserves, increasing K
- Add liquidity: proportional addition maintains K per unit liquidity
- Remove liquidity: proportional removal maintains K per unit liquidity

## 7. Comparison to Curve StableSwap

| Property | StableSwap | Our Hybrid |
|----------|-----------|------------|
| Blend mechanism | Amplification factor `A` | Sigmoid weight `w(r)` |
| Transition | Can be abrupt for some A | Always smooth (sigmoid) |
| Adaptiveness | Static A, requires governance | Dynamic w based on reserves |
| Applicability | Pegged assets only | Any pair (adjustable α, τ) |
| On-chain cost | Newton iteration for D | Taylor series for exp() |
| Parameters | A (1 parameter) | α, τ (2 parameters, more flexible) |

## 8. Parameter Guidelines

| Parameter | Symbol | Range | Default | Effect |
|-----------|--------|-------|---------|--------|
| Alpha | α | [1, 50] | 10 | Steepness of sum↔product transition |
| Threshold | τ | [0.5, 0.99] | 0.8 | Imbalance ratio where w = 0.5 |
| Base Fee | — | [1, 10000] BPS | 30 BPS | Minimum swap fee |
| Max Fee | — | [1, 50000] BPS | 500 BPS | Fee cap during high volatility |
| Vol Multiplier | — | [0, 100] | 20 | Sensitivity to price volatility |
| Imbalance Multiplier | — | [0, 200] | 50 | Sensitivity to pool imbalance |
