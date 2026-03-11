// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "./FullMath.sol";
import "./SafeCastLib.sol";
import "./FixedPointMath.sol";

/// @title SqrtPriceMath
/// @notice Computes token amount deltas from sqrt price changes and liquidity
/// @dev Implements the math for converting between sqrt price, liquidity, and token amounts
///      in concentrated liquidity positions. Uses Q64.96 fixed-point for sqrt prices.
library SqrtPriceMath {
    using SafeCastLib for uint256;

    error SqrtPriceMathInvalidPrice();
    error SqrtPriceMathInvalidLiquidity();
    error SqrtPriceMathOverflow();

    uint256 internal constant Q96 = 1 << 96;

    /// @notice Gets the next sqrt price given an input amount of token0 or token1
    /// @param sqrtPriceX96 The starting sqrt price (Q64.96)
    /// @param liquidity The amount of usable liquidity
    /// @param amountIn How much of token0 or token1 is being swapped in
    /// @param zeroForOne Whether the input is token0
    /// @return sqrtPriceNextX96 The next sqrt price after the swap
    function getNextSqrtPriceFromInput(
        uint160 sqrtPriceX96,
        uint128 liquidity,
        uint256 amountIn,
        bool zeroForOne
    ) internal pure returns (uint160 sqrtPriceNextX96) {
        if (sqrtPriceX96 == 0) revert SqrtPriceMathInvalidPrice();
        if (liquidity == 0) revert SqrtPriceMathInvalidLiquidity();

        if (zeroForOne) {
            sqrtPriceNextX96 = getNextSqrtPriceFromAmount0RoundingUp(
                sqrtPriceX96, liquidity, amountIn, true
            );
        } else {
            sqrtPriceNextX96 = getNextSqrtPriceFromAmount1RoundingDown(
                sqrtPriceX96, liquidity, amountIn, true
            );
        }
    }

    /// @notice Gets the next sqrt price given an output amount of token0 or token1
    /// @param sqrtPriceX96 The starting sqrt price (Q64.96)
    /// @param liquidity The amount of usable liquidity
    /// @param amountOut How much of token0 or token1 is being swapped out
    /// @param zeroForOne Whether the output is token1
    /// @return sqrtPriceNextX96 The next sqrt price after the swap
    function getNextSqrtPriceFromOutput(
        uint160 sqrtPriceX96,
        uint128 liquidity,
        uint256 amountOut,
        bool zeroForOne
    ) internal pure returns (uint160 sqrtPriceNextX96) {
        if (sqrtPriceX96 == 0) revert SqrtPriceMathInvalidPrice();
        if (liquidity == 0) revert SqrtPriceMathInvalidLiquidity();

        if (zeroForOne) {
            sqrtPriceNextX96 = getNextSqrtPriceFromAmount1RoundingDown(
                sqrtPriceX96, liquidity, amountOut, false
            );
        } else {
            sqrtPriceNextX96 = getNextSqrtPriceFromAmount0RoundingUp(
                sqrtPriceX96, liquidity, amountOut, false
            );
        }
    }

    /// @notice Gets the next sqrt price from an amount of token0
    /// @dev Always rounds up, because in the exact output case we need to move the price at least far enough
    ///      to get the desired output, and in the exact input case (swapping token0 for token1) we need the
    ///      lower sqrt price to be slightly higher for the correct output
    function getNextSqrtPriceFromAmount0RoundingUp(
        uint160 sqrtPriceX96,
        uint128 liquidity,
        uint256 amount,
        bool add
    ) internal pure returns (uint160) {
        if (amount == 0) return sqrtPriceX96;
        uint256 numerator1 = uint256(liquidity) << 96;

        if (add) {
            uint256 product = amount * sqrtPriceX96;
            if (product / amount == sqrtPriceX96) {
                uint256 denominator = numerator1 + product;
                if (denominator >= numerator1) {
                    return SafeCastLib.toUint160(
                        FullMath.mulDivRoundingUp(numerator1, sqrtPriceX96, denominator)
                    );
                }
            }
            // Fallback for overflow case
            return SafeCastLib.toUint160(
                _divRoundingUp(numerator1, numerator1 / sqrtPriceX96 + amount)
            );
        } else {
            uint256 product = amount * sqrtPriceX96;
            if (product / amount != sqrtPriceX96) revert SqrtPriceMathOverflow();
            if (numerator1 <= product) revert SqrtPriceMathOverflow();
            uint256 denominator = numerator1 - product;
            return SafeCastLib.toUint160(
                FullMath.mulDivRoundingUp(numerator1, sqrtPriceX96, denominator)
            );
        }
    }

    /// @notice Gets the next sqrt price from an amount of token1
    /// @dev Always rounds down, because in the exact output case we need to move the price at least far enough
    function getNextSqrtPriceFromAmount1RoundingDown(
        uint160 sqrtPriceX96,
        uint128 liquidity,
        uint256 amount,
        bool add
    ) internal pure returns (uint160) {
        if (add) {
            uint256 quotient = (amount <= type(uint160).max)
                ? (amount << 96) / liquidity
                : FullMath.mulDiv(amount, Q96, liquidity);
            return SafeCastLib.toUint160(uint256(sqrtPriceX96) + quotient);
        } else {
            uint256 quotient = (amount <= type(uint160).max)
                ? _divRoundingUp(amount << 96, liquidity)
                : FullMath.mulDivRoundingUp(amount, Q96, liquidity);
            if (sqrtPriceX96 <= quotient) revert SqrtPriceMathOverflow();
            return uint160(uint256(sqrtPriceX96) - quotient);
        }
    }

    /// @notice Gets the amount0 delta between two sqrt prices
    /// @param sqrtRatioAX96 The lower sqrt price
    /// @param sqrtRatioBX96 The upper sqrt price
    /// @param liquidity The amount of liquidity
    /// @param roundUp Whether to round the amount up or down
    /// @return amount0 The amount of token0 required to cover the position
    function getAmount0Delta(
        uint160 sqrtRatioAX96,
        uint160 sqrtRatioBX96,
        uint128 liquidity,
        bool roundUp
    ) internal pure returns (uint256 amount0) {
        if (sqrtRatioAX96 > sqrtRatioBX96) {
            (sqrtRatioAX96, sqrtRatioBX96) = (sqrtRatioBX96, sqrtRatioAX96);
        }

        uint256 numerator1 = uint256(liquidity) << 96;
        uint256 numerator2 = sqrtRatioBX96 - sqrtRatioAX96;

        if (sqrtRatioAX96 == 0) revert SqrtPriceMathInvalidPrice();

        amount0 = roundUp
            ? _divRoundingUp(
                FullMath.mulDivRoundingUp(numerator1, numerator2, sqrtRatioBX96),
                sqrtRatioAX96
            )
            : FullMath.mulDiv(numerator1, numerator2, sqrtRatioBX96) / sqrtRatioAX96;
    }

    /// @notice Gets the amount1 delta between two sqrt prices
    /// @param sqrtRatioAX96 The lower sqrt price
    /// @param sqrtRatioBX96 The upper sqrt price
    /// @param liquidity The amount of liquidity
    /// @param roundUp Whether to round the amount up or down
    /// @return amount1 The amount of token1 required to cover the position
    function getAmount1Delta(
        uint160 sqrtRatioAX96,
        uint160 sqrtRatioBX96,
        uint128 liquidity,
        bool roundUp
    ) internal pure returns (uint256 amount1) {
        if (sqrtRatioAX96 > sqrtRatioBX96) {
            (sqrtRatioAX96, sqrtRatioBX96) = (sqrtRatioBX96, sqrtRatioAX96);
        }

        amount1 = roundUp
            ? FullMath.mulDivRoundingUp(liquidity, sqrtRatioBX96 - sqrtRatioAX96, Q96)
            : FullMath.mulDiv(liquidity, sqrtRatioBX96 - sqrtRatioAX96, Q96);
    }

    /// @notice Signed version of getAmount0Delta
    /// @param sqrtRatioAX96 The lower sqrt price
    /// @param sqrtRatioBX96 The upper sqrt price
    /// @param liquidity The signed amount of liquidity
    /// @return amount0 The signed amount of token0
    function getAmount0Delta(
        uint160 sqrtRatioAX96,
        uint160 sqrtRatioBX96,
        int128 liquidity
    ) internal pure returns (int256 amount0) {
        if (liquidity < 0) {
            amount0 = -int256(getAmount0Delta(sqrtRatioAX96, sqrtRatioBX96, uint128(-liquidity), false));
        } else {
            amount0 = int256(getAmount0Delta(sqrtRatioAX96, sqrtRatioBX96, uint128(liquidity), true));
        }
    }

    /// @notice Signed version of getAmount1Delta
    /// @param sqrtRatioAX96 The lower sqrt price
    /// @param sqrtRatioBX96 The upper sqrt price
    /// @param liquidity The signed amount of liquidity
    /// @return amount1 The signed amount of token1
    function getAmount1Delta(
        uint160 sqrtRatioAX96,
        uint160 sqrtRatioBX96,
        int128 liquidity
    ) internal pure returns (int256 amount1) {
        if (liquidity < 0) {
            amount1 = -int256(getAmount1Delta(sqrtRatioAX96, sqrtRatioBX96, uint128(-liquidity), false));
        } else {
            amount1 = int256(getAmount1Delta(sqrtRatioAX96, sqrtRatioBX96, uint128(liquidity), true));
        }
    }

    /// @dev Division rounding up helper
    function _divRoundingUp(uint256 x, uint256 y) private pure returns (uint256 z) {
        assembly {
            z := add(div(x, y), gt(mod(x, y), 0))
        }
    }
}
