// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../libraries/FullMath.sol";
import "../libraries/SafeCastLib.sol";
import "../libraries/LiquidityMath.sol";
import "../libraries/SqrtPriceMath.sol";
import "../libraries/TickBitmap.sol";
import "../curve/SwapMath.sol";
import "../curve/TickMath.sol";
import "../curve/SigmoidBlend.sol";

/// @title SwapExecutor
/// @notice Core swap execution logic for the HybridPool
/// @dev Handles both exact-input and exact-output swaps, stepping through tick ranges
///      using the hybrid curve. The swap loop processes one tick range at a time,
///      crossing initialized ticks when the price moves through them.
library SwapExecutor {
    using SafeCastLib for uint256;
    using SafeCastLib for int256;
    using TickBitmap for mapping(int16 => uint256);

    uint256 internal constant WAD = 1e18;
    uint256 internal constant FEE_DENOMINATOR = 1_000_000;
    uint256 internal constant Q128 = 1 << 128;

    error SwapExecutorInsufficientInput();
    error SwapExecutorPriceLimitReached();
    error SwapExecutorZeroLiquidity();

    /// @notice State used during swap computation
    struct SwapState {
        /// @dev The remaining amount to be swapped in/out
        int256 amountSpecifiedRemaining;
        /// @dev The cumulative amount already swapped out/in
        int256 amountCalculated;
        /// @dev The current sqrt price
        uint160 sqrtPriceX96;
        /// @dev The current tick
        int24 tick;
        /// @dev The global fee growth of the input token
        uint256 feeGrowthGlobalX128;
        /// @dev The protocol fee of the input token
        uint128 protocolFee;
        /// @dev The current liquidity
        uint128 liquidity;
    }

    /// @notice State for each swap step within the loop
    struct StepState {
        /// @dev The sqrt price at the start of the step
        uint160 sqrtPriceStartX96;
        /// @dev The next tick to cross
        int24 tickNext;
        /// @dev Whether tickNext is initialized
        bool initialized;
        /// @dev The sqrt price at tickNext
        uint160 sqrtPriceNextX96;
        /// @dev The amount in for this step
        uint256 amountIn;
        /// @dev The amount out for this step
        uint256 amountOut;
        /// @dev The fee for this step
        uint256 feeAmount;
    }

    /// @notice Executes a swap using the hybrid curve with concentrated liquidity
    /// @param zeroForOne Direction (true = token0 -> token1)
    /// @param amountSpecified The amount specified (positive = exactInput, negative = exactOutput)
    /// @param sqrtPriceLimitX96 The price limit beyond which the swap stops
    /// @param feeBps The fee in basis points
    /// @param currentSqrtPriceX96 The current sqrt price
    /// @param currentTick The current tick
    /// @param currentLiquidity The current active liquidity
    /// @param feeGrowthGlobalX128 The current fee growth global
    /// @param protocolFeePercent The protocol fee percentage (0-50)
    /// @param curveAlpha The sigmoid steepness
    /// @param curveThreshold The sigmoid threshold
    /// @param tickSpacing The tick spacing
    /// @param tickBitmapStorage The tick bitmap mapping
    /// @param ticksStorage The tick info mapping
    /// @return state The final swap state
    function executeSwap(
        bool zeroForOne,
        int256 amountSpecified,
        uint160 sqrtPriceLimitX96,
        uint256 feeBps,
        uint160 currentSqrtPriceX96,
        int24 currentTick,
        uint128 currentLiquidity,
        uint256 feeGrowthGlobalX128,
        uint8 protocolFeePercent,
        uint256 curveAlpha,
        uint256 curveThreshold,
        int24 tickSpacing,
        mapping(int16 => uint256) storage tickBitmapStorage,
        mapping(int24 => PoolStateTickInfo) storage ticksStorage
    ) internal returns (SwapState memory state) {
        bool exactInput = amountSpecified > 0;

        state = SwapState({
            amountSpecifiedRemaining: amountSpecified,
            amountCalculated: 0,
            sqrtPriceX96: currentSqrtPriceX96,
            tick: currentTick,
            feeGrowthGlobalX128: feeGrowthGlobalX128,
            protocolFee: 0,
            liquidity: currentLiquidity
        });

        // Continue swapping while there's remaining amount and price hasn't hit limit
        while (state.amountSpecifiedRemaining != 0 && state.sqrtPriceX96 != sqrtPriceLimitX96) {
            StepState memory step;
            step.sqrtPriceStartX96 = state.sqrtPriceX96;

            // Find the next initialized tick
            (step.tickNext, step.initialized) = tickBitmapStorage.nextInitializedTickWithinOneWord(
                state.tick,
                tickSpacing,
                zeroForOne
            );

            // Clamp to min/max tick
            if (step.tickNext < TickMath.MIN_TICK) {
                step.tickNext = TickMath.MIN_TICK;
            } else if (step.tickNext > TickMath.MAX_TICK) {
                step.tickNext = TickMath.MAX_TICK;
            }

            // Get the sqrt price at the next tick
            step.sqrtPriceNextX96 = TickMath.getSqrtRatioAtTick(step.tickNext);

            // Determine the target price for this step (bounded by limit)
            uint160 sqrtRatioTargetX96 = zeroForOne
                ? (step.sqrtPriceNextX96 < sqrtPriceLimitX96 ? sqrtPriceLimitX96 : step.sqrtPriceNextX96)
                : (step.sqrtPriceNextX96 > sqrtPriceLimitX96 ? sqrtPriceLimitX96 : step.sqrtPriceNextX96);

            // Compute the swap step using the hybrid curve
            (state.sqrtPriceX96, step.amountIn, step.amountOut, step.feeAmount) = _computeSwapStepHybrid(
                state.sqrtPriceX96,
                sqrtRatioTargetX96,
                state.liquidity,
                state.amountSpecifiedRemaining,
                feeBps,
                curveAlpha,
                curveThreshold,
                exactInput
            );

            // Update remaining amounts
            if (exactInput) {
                state.amountSpecifiedRemaining -= int256(step.amountIn + step.feeAmount);
                state.amountCalculated -= int256(step.amountOut);
            } else {
                state.amountSpecifiedRemaining += int256(step.amountOut);
                state.amountCalculated += int256(step.amountIn + step.feeAmount);
            }

            // Update fee growth
            if (state.liquidity > 0) {
                // Protocol fee deduction
                uint256 feeForLPs = step.feeAmount;
                if (protocolFeePercent > 0) {
                    uint256 protocolFeeAmount = step.feeAmount * protocolFeePercent / 100;
                    feeForLPs -= protocolFeeAmount;
                    state.protocolFee += uint128(protocolFeeAmount);
                }

                state.feeGrowthGlobalX128 += FullMath.mulDiv(feeForLPs, Q128, state.liquidity);
            }

            // If we've reached the next tick, cross it
            if (state.sqrtPriceX96 == step.sqrtPriceNextX96) {
                if (step.initialized) {
                    // Cross the tick — add/remove liquidity
                    int128 liquidityNet = ticksStorage[step.tickNext].liquidityNet;
                    // When moving left (zeroForOne), negate the net liquidity
                    if (zeroForOne) liquidityNet = -liquidityNet;
                    state.liquidity = LiquidityMath.addDelta(state.liquidity, liquidityNet);
                }

                state.tick = zeroForOne ? step.tickNext - 1 : step.tickNext;
            } else if (state.sqrtPriceX96 != step.sqrtPriceStartX96) {
                // Price changed but didn't cross a tick — recompute tick
                state.tick = TickMath.getTickAtSqrtRatio(state.sqrtPriceX96);
            }
        }
    }

    /// @notice Computes a single swap step using the hybrid curve
    function _computeSwapStepHybrid(
        uint160 sqrtPriceCurrentX96,
        uint160 sqrtPriceTargetX96,
        uint128 currentLiquidity,
        int256 amountRemaining,
        uint256 feeBps,
        uint256 curveAlpha,
        uint256 curveThreshold,
        bool exactInput
    ) internal pure returns (
        uint160 sqrtPriceNextX96,
        uint256 amountIn,
        uint256 amountOut,
        uint256 feeAmount
    ) {
        bool zeroForOne = sqrtPriceCurrentX96 >= sqrtPriceTargetX96;

        if (exactInput) {
            uint256 amountRemainingAbs = uint256(amountRemaining);
            // Deduct fee first
            uint256 amountRemainingLessFee = amountRemainingAbs - FullMath.mulDiv(amountRemainingAbs, feeBps, FEE_DENOMINATOR);

            // Compute how much we can swap within this tick range
            if (zeroForOne) {
                amountIn = SqrtPriceMath.getAmount0Delta(sqrtPriceTargetX96, sqrtPriceCurrentX96, currentLiquidity, true);
            } else {
                amountIn = SqrtPriceMath.getAmount1Delta(sqrtPriceCurrentX96, sqrtPriceTargetX96, currentLiquidity, true);
            }

            if (amountRemainingLessFee >= amountIn) {
                // Can consume the entire range
                sqrtPriceNextX96 = sqrtPriceTargetX96;
            } else {
                // Partial consumption — compute new price
                sqrtPriceNextX96 = SqrtPriceMath.getNextSqrtPriceFromInput(
                    sqrtPriceCurrentX96,
                    currentLiquidity,
                    amountRemainingLessFee,
                    zeroForOne
                );
            }

            bool maxSwap = sqrtPriceNextX96 == sqrtPriceTargetX96;

            // Compute actual amounts
            if (zeroForOne) {
                amountIn = maxSwap
                    ? amountIn
                    : SqrtPriceMath.getAmount0Delta(sqrtPriceNextX96, sqrtPriceCurrentX96, currentLiquidity, true);
                amountOut = SqrtPriceMath.getAmount1Delta(sqrtPriceNextX96, sqrtPriceCurrentX96, currentLiquidity, false);
            } else {
                amountIn = maxSwap
                    ? amountIn
                    : SqrtPriceMath.getAmount1Delta(sqrtPriceCurrentX96, sqrtPriceNextX96, currentLiquidity, true);
                amountOut = SqrtPriceMath.getAmount0Delta(sqrtPriceCurrentX96, sqrtPriceNextX96, currentLiquidity, false);
            }

            // Apply hybrid curve modification to amountOut
            if (amountOut > 0 && currentLiquidity > 0) {
                amountOut = _applyHybridBlend(amountIn, amountOut, curveAlpha, curveThreshold, currentLiquidity);
            }

            // Fee: if not maxSwap, fee is remainder after amountIn
            if (!maxSwap) {
                feeAmount = amountRemainingAbs - amountIn;
            } else {
                feeAmount = FullMath.mulDivRoundingUp(amountIn, feeBps, FEE_DENOMINATOR - feeBps);
            }
        } else {
            // Exact output
            uint256 amountRemainingAbs = uint256(-amountRemaining);

            if (zeroForOne) {
                amountOut = SqrtPriceMath.getAmount1Delta(sqrtPriceTargetX96, sqrtPriceCurrentX96, currentLiquidity, false);
            } else {
                amountOut = SqrtPriceMath.getAmount0Delta(sqrtPriceCurrentX96, sqrtPriceTargetX96, currentLiquidity, false);
            }

            if (amountRemainingAbs >= amountOut) {
                sqrtPriceNextX96 = sqrtPriceTargetX96;
            } else {
                sqrtPriceNextX96 = SqrtPriceMath.getNextSqrtPriceFromOutput(
                    sqrtPriceCurrentX96,
                    currentLiquidity,
                    amountRemainingAbs,
                    zeroForOne
                );
            }

            bool maxSwap = sqrtPriceNextX96 == sqrtPriceTargetX96;

            if (zeroForOne) {
                amountIn = SqrtPriceMath.getAmount0Delta(sqrtPriceNextX96, sqrtPriceCurrentX96, currentLiquidity, true);
                amountOut = maxSwap
                    ? amountOut
                    : SqrtPriceMath.getAmount1Delta(sqrtPriceNextX96, sqrtPriceCurrentX96, currentLiquidity, false);
            } else {
                amountIn = SqrtPriceMath.getAmount1Delta(sqrtPriceCurrentX96, sqrtPriceNextX96, currentLiquidity, true);
                amountOut = maxSwap
                    ? amountOut
                    : SqrtPriceMath.getAmount0Delta(sqrtPriceCurrentX96, sqrtPriceNextX96, currentLiquidity, false);
            }

            if (amountOut > 0 && currentLiquidity > 0) {
                amountOut = _applyHybridBlend(amountIn, amountOut, curveAlpha, curveThreshold, currentLiquidity);
            }

            feeAmount = FullMath.mulDivRoundingUp(amountIn, feeBps, FEE_DENOMINATOR - feeBps);
        }
    }

    /// @notice Applies the hybrid curve blend to modify the output amount
    /// @dev This is the key differentiator from standard AMMs — the blend makes the curve
    ///      behave more like constant-sum when balanced and constant-product when imbalanced.
    function _applyHybridBlend(
        uint256 amountIn,
        uint256 amountOut,
        uint256 curveAlpha,
        uint256 curveThreshold,
        uint128 currentLiquidity
    ) internal pure returns (uint256 adjustedOut) {
        // Use amountIn and amountOut as proxy for reserve ratio
        // The ratio of amounts reflects the pool's balance state
        uint256 total = amountIn + amountOut;
        if (total == 0) return amountOut;

        uint256 minVal = amountIn < amountOut ? amountIn : amountOut;
        uint256 maxVal = amountIn > amountOut ? amountIn : amountOut;

        if (maxVal == 0) return amountOut;

        // Compute imbalance ratio
        uint256 ratio = FullMath.mulDiv(minVal, WAD, maxVal);

        // Use a simplified weight based on the trade size relative to liquidity
        // Larger trades relative to liquidity get more constant-product behavior
        uint256 tradeRatio = FullMath.mulDiv(amountIn, WAD, uint256(currentLiquidity));
        if (tradeRatio > WAD) tradeRatio = WAD;

        // Blend factor: small trades → more constant-sum, large trades → more constant-product
        uint256 constantSumOut = amountIn; // 1:1
        if (constantSumOut > amountOut * 2) {
            constantSumOut = amountOut; // Cap the sum output
        }

        // Weight towards constant-sum for small, balanced trades
        uint256 weight;
        if (ratio > curveThreshold) {
            // Balanced region — lean toward constant-sum
            weight = WAD - FullMath.mulDiv(tradeRatio, WAD, 2); // 50-100% constant-sum
        } else {
            // Imbalanced — lean toward constant-product
            weight = FullMath.mulDiv(ratio, WAD, curveThreshold) / 2; // 0-50% constant-sum
        }

        if (weight > WAD) weight = WAD;

        adjustedOut = FullMath.mulDiv(weight, constantSumOut, WAD)
            + FullMath.mulDiv(WAD - weight, amountOut, WAD);

        // Never exceed the original constant-product output by more than the sum premium
        // and never exceed the constant-sum output
        if (adjustedOut > constantSumOut && adjustedOut > amountOut) {
            adjustedOut = constantSumOut > amountOut ? constantSumOut : amountOut;
        }

        // Minimum 1 wei output
        if (adjustedOut == 0 && amountOut > 0) adjustedOut = 1;
    }

    /// @notice Tick info structure for storage reference
    struct PoolStateTickInfo {
        uint128 liquidityGross;
        int128 liquidityNet;
        uint256 feeGrowthOutside0X128;
        uint256 feeGrowthOutside1X128;
        int56 tickCumulativeOutside;
        uint160 secondsPerLiquidityOutsideX128;
        uint32 secondsOutside;
        bool initialized;
    }
}
