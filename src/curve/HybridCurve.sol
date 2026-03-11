// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../interfaces/IHybridCurve.sol";
import "../libraries/FullMath.sol";
import "../libraries/FixedPointMath.sol";
import "./ConstantProductMath.sol";
import "./ConstantSumMath.sol";
import "./SigmoidBlend.sol";
import "./InvariantCalculator.sol";

/// @title HybridCurve
/// @notice Core hybrid constant-sum/constant-product curve with sigmoid blending
/// @dev This is the mathematical heart of the AMM. The sigmoid blend weight dynamically
///      transitions between constant-sum (low slippage near peg) and constant-product
///      (infinite liquidity, can never drain) based on pool imbalance.
///
///      Balanced pool (r ≈ 1) → w ≈ 1 → constant-sum behavior (like order book)
///      Imbalanced pool (r → 0) → w ≈ 0 → constant-product behavior (like Uniswap)
contract HybridCurve is IHybridCurve {
    using FullMath for uint256;
    using FixedPointMath for uint256;

    /// @dev WAD precision (18 decimals)
    uint256 internal constant WAD = 1e18;

    /// @notice Sigmoid steepness parameter (WAD precision)
    /// @dev Higher alpha = sharper transition between sum and product
    uint256 public override alpha;

    /// @notice Sigmoid transition threshold (WAD precision)
    /// @dev The imbalance ratio at which the weight equals exactly 0.5
    uint256 public override threshold;

    error HybridCurveZeroAmount();
    error HybridCurveZeroReserve();
    error HybridCurveInsufficientOutput();
    error HybridCurveInvalidParams();
    error HybridCurveInvariantViolation();

    event CurveParametersUpdated(uint256 newAlpha, uint256 newThreshold);

    /// @notice Constructs the hybrid curve with given parameters
    /// @param _alpha The sigmoid steepness (WAD, e.g., 10e18 for alpha=10)
    /// @param _threshold The transition point (WAD, e.g., 8e17 for threshold=0.8)
    constructor(uint256 _alpha, uint256 _threshold) {
        if (!SigmoidBlend.validateParams(_alpha, _threshold)) {
            revert HybridCurveInvalidParams();
        }
        alpha = _alpha;
        threshold = _threshold;
    }

    /// @inheritdoc IHybridCurve
    function getAmountOut(
        uint256 reserveIn,
        uint256 reserveOut,
        uint256 amountIn
    ) external view override returns (uint256 amountOut, uint256 newWeight) {
        if (amountIn == 0) revert HybridCurveZeroAmount();
        if (reserveIn == 0 || reserveOut == 0) revert HybridCurveZeroReserve();

        // Step 1: Get current blend weight
        uint256 weight = SigmoidBlend.calculateWeight(reserveIn, reserveOut, alpha, threshold);

        // Step 2: Calculate constant-sum output (1:1, capped at reserveOut)
        uint256 sumOut = amountIn;
        if (sumOut > reserveOut - 1) {
            sumOut = reserveOut - 1; // Always leave at least 1 wei
        }

        // Step 3: Calculate constant-product output
        uint256 productOut = FullMath.mulDiv(reserveOut, amountIn, reserveIn + amountIn);
        if (productOut >= reserveOut) {
            productOut = reserveOut - 1;
        }

        // Step 4: Blend outputs using sigmoid weight
        // amountOut = w * sumOut + (1 - w) * productOut
        uint256 weightedSum = FullMath.mulDiv(weight, sumOut, WAD);
        uint256 weightedProduct = FullMath.mulDiv(WAD - weight, productOut, WAD);
        amountOut = weightedSum + weightedProduct;

        // Safety cap: output cannot exceed reserveOut - 1
        if (amountOut >= reserveOut) {
            amountOut = reserveOut - 1;
        }

        // Compute new weight after swap
        uint256 newReserveIn = reserveIn + amountIn;
        uint256 newReserveOut = reserveOut - amountOut;
        newWeight = SigmoidBlend.calculateWeight(newReserveIn, newReserveOut, alpha, threshold);
    }

    /// @inheritdoc IHybridCurve
    function getAmountIn(
        uint256 reserveIn,
        uint256 reserveOut,
        uint256 amountOut
    ) external view override returns (uint256 amountIn) {
        if (amountOut == 0) revert HybridCurveZeroAmount();
        if (reserveIn == 0 || reserveOut == 0) revert HybridCurveZeroReserve();
        if (amountOut >= reserveOut) revert HybridCurveInsufficientOutput();

        // Get current blend weight
        uint256 weight = SigmoidBlend.calculateWeight(reserveIn, reserveOut, alpha, threshold);

        // Constant-sum: amountIn = amountOut (1:1)
        uint256 sumIn = amountOut;

        // Constant-product: amountIn = reserveIn * amountOut / (reserveOut - amountOut) + 1
        uint256 productIn = FullMath.mulDivRoundingUp(reserveIn, amountOut, reserveOut - amountOut);

        // Blend: inverse weighted combination
        // For exact output, we use the inverse blend
        // amountIn = w * sumIn + (1 - w) * productIn
        uint256 weightedSum = FullMath.mulDiv(weight, sumIn, WAD);
        uint256 weightedProduct = FullMath.mulDivRoundingUp(WAD - weight, productIn, WAD);
        amountIn = weightedSum + weightedProduct;

        // Round up to ensure the pool doesn't lose value
        if (amountIn == 0) amountIn = 1;
    }

    /// @inheritdoc IHybridCurve
    function computeInvariant(
        uint256 reserve0,
        uint256 reserve1,
        uint256 weight
    ) external pure override returns (uint256 k) {
        k = InvariantCalculator.computeHybridK(reserve0, reserve1, weight);
    }

    /// @inheritdoc IHybridCurve
    function verifyInvariant(
        uint256 r0Before,
        uint256 r1Before,
        uint256 r0After,
        uint256 r1After
    ) external view override returns (bool valid) {
        valid = InvariantCalculator.validateSwap(
            r0Before, r1Before, r0After, r1After, alpha, threshold
        );
    }

    /// @inheritdoc IHybridCurve
    function getWeight(
        uint256 reserve0,
        uint256 reserve1
    ) external view override returns (uint256 weight) {
        weight = SigmoidBlend.calculateWeight(reserve0, reserve1, alpha, threshold);
    }

    /// @notice Computes the spot price using the hybrid curve
    /// @param reserve0 The reserve of token0
    /// @param reserve1 The reserve of token1
    /// @return price The spot price in WAD (price of token0 in terms of token1)
    function getSpotPrice(
        uint256 reserve0,
        uint256 reserve1
    ) external view returns (uint256 price) {
        if (reserve0 == 0 || reserve1 == 0) revert HybridCurveZeroReserve();

        uint256 weight = SigmoidBlend.calculateWeight(reserve0, reserve1, alpha, threshold);

        // Hybrid spot price = w * 1 + (1-w) * (reserve1/reserve0)
        // = w + (1-w) * reserve1/reserve0
        uint256 productPrice = FullMath.mulDiv(reserve1, WAD, reserve0);
        price = FullMath.mulDiv(weight, WAD, WAD)
            + FullMath.mulDiv(WAD - weight, productPrice, WAD);
    }

    /// @notice Computes the price impact of a swap
    /// @param reserveIn Input token reserve
    /// @param reserveOut Output token reserve
    /// @param amountIn Input amount
    /// @return impactBps Price impact in basis points
    function getPriceImpact(
        uint256 reserveIn,
        uint256 reserveOut,
        uint256 amountIn
    ) external view returns (uint256 impactBps) {
        if (reserveIn == 0 || reserveOut == 0) revert HybridCurveZeroReserve();
        if (amountIn == 0) return 0;

        // Get spot price before
        uint256 weight = SigmoidBlend.calculateWeight(reserveIn, reserveOut, alpha, threshold);
        uint256 spotPriceBefore = FullMath.mulDiv(weight, WAD, WAD)
            + FullMath.mulDiv(WAD - weight, FullMath.mulDiv(reserveOut, WAD, reserveIn), WAD);

        // Get effective price of the trade
        (uint256 amountOut,) = this.getAmountOut(reserveIn, reserveOut, amountIn);
        uint256 effectivePrice = FullMath.mulDiv(amountOut, WAD, amountIn);

        // Impact = (spotPriceBefore - effectivePrice) / spotPriceBefore * 10000
        if (effectivePrice >= spotPriceBefore) {
            impactBps = 0;
        } else {
            impactBps = FullMath.mulDiv(spotPriceBefore - effectivePrice, 10000, spotPriceBefore);
        }
    }

    /// @notice Computes both sum and product outputs for a given input (for transparency)
    /// @param reserveIn Input reserve
    /// @param reserveOut Output reserve
    /// @param amountIn Input amount
    /// @return sumOut The constant-sum output
    /// @return productOut The constant-product output
    /// @return weight The blend weight used
    function getComponentOutputs(
        uint256 reserveIn,
        uint256 reserveOut,
        uint256 amountIn
    ) external view returns (uint256 sumOut, uint256 productOut, uint256 weight) {
        if (reserveIn == 0 || reserveOut == 0) revert HybridCurveZeroReserve();

        weight = SigmoidBlend.calculateWeight(reserveIn, reserveOut, alpha, threshold);

        sumOut = amountIn;
        if (sumOut > reserveOut - 1) sumOut = reserveOut - 1;

        productOut = FullMath.mulDiv(reserveOut, amountIn, reserveIn + amountIn);
        if (productOut >= reserveOut) productOut = reserveOut - 1;
    }

    /// @notice Updates curve parameters (only callable by authorized governance)
    /// @param _alpha New sigmoid steepness
    /// @param _threshold New transition threshold
    function _updateParameters(uint256 _alpha, uint256 _threshold) internal {
        if (!SigmoidBlend.validateParams(_alpha, _threshold)) {
            revert HybridCurveInvalidParams();
        }
        alpha = _alpha;
        threshold = _threshold;
        emit CurveParametersUpdated(_alpha, _threshold);
    }
}
