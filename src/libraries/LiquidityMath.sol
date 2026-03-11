// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title LiquidityMath
/// @notice Safe liquidity delta calculations for adding/removing liquidity at tick crossings
/// @dev Used when crossing initialized ticks during swaps to adjust active liquidity
library LiquidityMath {
    error LiquidityMathAddOverflow();
    error LiquidityMathSubUnderflow();

    /// @notice Add a signed liquidity delta to liquidity and revert if it overflows or underflows
    /// @param x The liquidity before change
    /// @param y The delta by which liquidity should be changed
    /// @return z The liquidity after the delta is applied
    function addDelta(uint128 x, int128 y) internal pure returns (uint128 z) {
        if (y < 0) {
            uint128 yAbs = uint128(-y);
            if (x < yAbs) revert LiquidityMathSubUnderflow();
            z = x - yAbs;
        } else {
            uint128 yAbs = uint128(y);
            z = x + yAbs;
            if (z < x) revert LiquidityMathAddOverflow();
        }
    }

    /// @notice Safe addition of two uint128 liquidity values
    /// @param a First liquidity value
    /// @param b Second liquidity value
    /// @return c The sum
    function addLiquidity(uint128 a, uint128 b) internal pure returns (uint128 c) {
        c = a + b;
        if (c < a) revert LiquidityMathAddOverflow();
    }

    /// @notice Safe subtraction of two uint128 liquidity values
    /// @param a First liquidity value (must be >= b)
    /// @param b Second liquidity value
    /// @return c The difference
    function subLiquidity(uint128 a, uint128 b) internal pure returns (uint128 c) {
        if (a < b) revert LiquidityMathSubUnderflow();
        c = a - b;
    }

    /// @notice Computes the liquidity amount for a given amount of token0 and price range
    /// @param sqrtRatioAX96 The lower sqrt price (Q64.96)
    /// @param sqrtRatioBX96 The upper sqrt price (Q64.96)
    /// @param amount0 The amount of token0
    /// @return liquidity The computed liquidity
    function getLiquidityForAmount0(
        uint160 sqrtRatioAX96,
        uint160 sqrtRatioBX96,
        uint256 amount0
    ) internal pure returns (uint128 liquidity) {
        if (sqrtRatioAX96 > sqrtRatioBX96) {
            (sqrtRatioAX96, sqrtRatioBX96) = (sqrtRatioBX96, sqrtRatioAX96);
        }
        uint256 intermediate = uint256(sqrtRatioAX96) * sqrtRatioBX96 / (1 << 96);
        uint256 result = amount0 * intermediate / (sqrtRatioBX96 - sqrtRatioAX96);
        if (result > type(uint128).max) revert LiquidityMathAddOverflow();
        liquidity = uint128(result);
    }

    /// @notice Computes the liquidity amount for a given amount of token1 and price range
    /// @param sqrtRatioAX96 The lower sqrt price (Q64.96)
    /// @param sqrtRatioBX96 The upper sqrt price (Q64.96)
    /// @param amount1 The amount of token1
    /// @return liquidity The computed liquidity
    function getLiquidityForAmount1(
        uint160 sqrtRatioAX96,
        uint160 sqrtRatioBX96,
        uint256 amount1
    ) internal pure returns (uint128 liquidity) {
        if (sqrtRatioAX96 > sqrtRatioBX96) {
            (sqrtRatioAX96, sqrtRatioBX96) = (sqrtRatioBX96, sqrtRatioAX96);
        }
        uint256 result = amount1 * (1 << 96) / (sqrtRatioBX96 - sqrtRatioAX96);
        if (result > type(uint128).max) revert LiquidityMathAddOverflow();
        liquidity = uint128(result);
    }

    /// @notice Computes the maximum liquidity for given amounts and price range
    /// @param sqrtRatioX96 The current sqrt price (Q64.96)
    /// @param sqrtRatioAX96 The lower sqrt price (Q64.96)
    /// @param sqrtRatioBX96 The upper sqrt price (Q64.96)
    /// @param amount0 The amount of token0 available
    /// @param amount1 The amount of token1 available
    /// @return liquidity The maximum liquidity achievable
    function getLiquidityForAmounts(
        uint160 sqrtRatioX96,
        uint160 sqrtRatioAX96,
        uint160 sqrtRatioBX96,
        uint256 amount0,
        uint256 amount1
    ) internal pure returns (uint128 liquidity) {
        if (sqrtRatioAX96 > sqrtRatioBX96) {
            (sqrtRatioAX96, sqrtRatioBX96) = (sqrtRatioBX96, sqrtRatioAX96);
        }

        if (sqrtRatioX96 <= sqrtRatioAX96) {
            // Current price below range: only token0
            liquidity = getLiquidityForAmount0(sqrtRatioAX96, sqrtRatioBX96, amount0);
        } else if (sqrtRatioX96 < sqrtRatioBX96) {
            // Current price within range: both tokens
            uint128 liquidity0 = getLiquidityForAmount0(sqrtRatioX96, sqrtRatioBX96, amount0);
            uint128 liquidity1 = getLiquidityForAmount1(sqrtRatioAX96, sqrtRatioX96, amount1);
            liquidity = liquidity0 < liquidity1 ? liquidity0 : liquidity1;
        } else {
            // Current price above range: only token1
            liquidity = getLiquidityForAmount1(sqrtRatioAX96, sqrtRatioBX96, amount1);
        }
    }
}
