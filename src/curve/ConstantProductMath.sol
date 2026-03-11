// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../libraries/FullMath.sol";
import "../libraries/FixedPointMath.sol";

/// @title ConstantProductMath
/// @notice Pure constant-product (x * y = k) swap math
/// @dev Implements the standard AMM formula used by Uniswap V2.
///      All functions are pure/view and stateless — this is a math library.
library ConstantProductMath {
    using FullMath for uint256;

    uint256 internal constant WAD = 1e18;

    error ConstantProductInsufficientReserve();
    error ConstantProductZeroAmount();
    error ConstantProductZeroReserve();

    /// @notice Computes the output amount for a given input using x*y=k
    /// @dev Formula: amountOut = reserveOut * amountIn / (reserveIn + amountIn)
    /// @param reserveIn The reserve of the input token
    /// @param reserveOut The reserve of the output token
    /// @param amountIn The input amount (before fees)
    /// @return amountOut The output amount
    function getAmountOut(
        uint256 reserveIn,
        uint256 reserveOut,
        uint256 amountIn
    ) internal pure returns (uint256 amountOut) {
        if (amountIn == 0) revert ConstantProductZeroAmount();
        if (reserveIn == 0 || reserveOut == 0) revert ConstantProductZeroReserve();

        // amountOut = reserveOut * amountIn / (reserveIn + amountIn)
        // Using FullMath to prevent overflow on the multiplication
        amountOut = FullMath.mulDiv(reserveOut, amountIn, reserveIn + amountIn);

        if (amountOut >= reserveOut) revert ConstantProductInsufficientReserve();
    }

    /// @notice Computes the input amount required for a desired output using x*y=k
    /// @dev Formula: amountIn = reserveIn * amountOut / (reserveOut - amountOut) + 1
    /// @param reserveIn The reserve of the input token
    /// @param reserveOut The reserve of the output token
    /// @param amountOut The desired output amount
    /// @return amountIn The required input amount
    function getAmountIn(
        uint256 reserveIn,
        uint256 reserveOut,
        uint256 amountOut
    ) internal pure returns (uint256 amountIn) {
        if (amountOut == 0) revert ConstantProductZeroAmount();
        if (reserveIn == 0 || reserveOut == 0) revert ConstantProductZeroReserve();
        if (amountOut >= reserveOut) revert ConstantProductInsufficientReserve();

        // amountIn = reserveIn * amountOut / (reserveOut - amountOut) + 1 (round up)
        amountIn = FullMath.mulDivRoundingUp(reserveIn, amountOut, reserveOut - amountOut);
    }

    /// @notice Computes the constant-product invariant k = x * y
    /// @param reserve0 The reserve of token0
    /// @param reserve1 The reserve of token1
    /// @return k The invariant value (scaled by WAD for compatibility with hybrid invariant)
    function computeK(uint256 reserve0, uint256 reserve1) internal pure returns (uint256 k) {
        // Scale to WAD to be compatible with the hybrid invariant calculation
        // k = r0 * r1 / WAD (so that it's in the same scale as the sum component)
        k = FullMath.mulDiv(reserve0, reserve1, WAD);
    }

    /// @notice Computes the spot price of token1 in terms of token0
    /// @dev Spot price = reserve1 / reserve0 (price of token0 in token1)
    /// @param reserve0 The reserve of token0
    /// @param reserve1 The reserve of token1
    /// @return price The spot price in WAD (1e18) precision
    function getSpotPrice(uint256 reserve0, uint256 reserve1) internal pure returns (uint256 price) {
        if (reserve0 == 0) revert ConstantProductZeroReserve();
        price = FullMath.mulDiv(reserve1, WAD, reserve0);
    }

    /// @notice Computes the price impact of a trade
    /// @param reserveIn The reserve of the input token
    /// @param reserveOut The reserve of the output token
    /// @param amountIn The input amount
    /// @return impactBps The price impact in basis points (1 BPS = 0.01%)
    function getPriceImpact(
        uint256 reserveIn,
        uint256 reserveOut,
        uint256 amountIn
    ) internal pure returns (uint256 impactBps) {
        if (reserveIn == 0 || reserveOut == 0) revert ConstantProductZeroReserve();

        // Price before: reserveOut / reserveIn
        // Price after: (reserveOut - amountOut) / (reserveIn + amountIn)
        // Impact = 1 - (priceAfter / priceBefore) in BPS

        uint256 amountOut = getAmountOut(reserveIn, reserveOut, amountIn);

        // Effective price = amountOut / amountIn (how much output per input)
        // Spot price = reserveOut / reserveIn
        // Impact = 1 - (effectivePrice / spotPrice)
        // = 1 - (amountOut * reserveIn) / (amountIn * reserveOut)

        uint256 numerator = FullMath.mulDiv(amountOut, reserveIn, 1);
        uint256 denominator = FullMath.mulDiv(amountIn, reserveOut, 1);

        if (numerator >= denominator) {
            impactBps = 0;
        } else {
            impactBps = FullMath.mulDiv(denominator - numerator, 10000, denominator);
        }
    }

    /// @notice Verifies the constant-product invariant holds after a swap
    /// @param r0Before Reserve0 before swap
    /// @param r1Before Reserve1 before swap
    /// @param r0After Reserve0 after swap
    /// @param r1After Reserve1 after swap
    /// @return valid Whether k_after >= k_before
    function verifyInvariant(
        uint256 r0Before,
        uint256 r1Before,
        uint256 r0After,
        uint256 r1After
    ) internal pure returns (bool valid) {
        // k_before = r0Before * r1Before
        // k_after = r0After * r1After
        // Must have k_after >= k_before (fees add to invariant)
        uint256 kBefore = computeK(r0Before, r1Before);
        uint256 kAfter = computeK(r0After, r1After);
        valid = kAfter >= kBefore;
    }

    /// @notice Compute the amount of the other token needed for proportional liquidity
    /// @param amountA The amount of token A being provided
    /// @param reserveA The current reserve of token A
    /// @param reserveB The current reserve of token B
    /// @return amountB The amount of token B needed
    function quote(
        uint256 amountA,
        uint256 reserveA,
        uint256 reserveB
    ) internal pure returns (uint256 amountB) {
        if (amountA == 0) revert ConstantProductZeroAmount();
        if (reserveA == 0 || reserveB == 0) revert ConstantProductZeroReserve();
        amountB = FullMath.mulDiv(amountA, reserveB, reserveA);
    }
}
