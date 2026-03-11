// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../libraries/FullMath.sol";
import "../libraries/FixedPointMath.sol";
import "./SigmoidBlend.sol";

/// @title PriceMath
/// @notice Price calculation utilities for the hybrid curve
/// @dev Computes spot prices, marginal prices, and price impacts using the
///      blended hybrid curve formula.
library PriceMath {
    using FullMath for uint256;

    uint256 internal constant WAD = 1e18;
    uint256 internal constant BPS = 10000;
    uint256 internal constant Q96 = 1 << 96;

    error PriceMathZeroReserve();
    error PriceMathZeroInput();

    /// @notice Computes the hybrid spot price (price of token0 in terms of token1)
    /// @dev P_hybrid = w * 1 + (1 - w) * (reserve1 / reserve0)
    ///      This is the instantaneous price for an infinitesimal trade.
    /// @param reserve0 Reserve of token0
    /// @param reserve1 Reserve of token1
    /// @param alpha Sigmoid steepness
    /// @param threshold Sigmoid transition point
    /// @return price The spot price in WAD
    function getSpotPrice(
        uint256 reserve0,
        uint256 reserve1,
        uint256 alpha,
        uint256 threshold
    ) internal pure returns (uint256 price) {
        if (reserve0 == 0 || reserve1 == 0) revert PriceMathZeroReserve();

        uint256 weight = SigmoidBlend.calculateWeight(reserve0, reserve1, alpha, threshold);

        // Constant-sum price is always 1 (WAD)
        uint256 sumPrice = WAD;

        // Constant-product price = reserve1 / reserve0
        uint256 productPrice = FullMath.mulDiv(reserve1, WAD, reserve0);

        // Blended: price = w * sumPrice + (1-w) * productPrice
        price = FullMath.mulDiv(weight, sumPrice, WAD)
            + FullMath.mulDiv(WAD - weight, productPrice, WAD);
    }

    /// @notice Computes the price impact of a trade
    /// @dev Impact = |P_after - P_before| / P_before expressed in BPS
    /// @param reserve0 Reserve of token0 (input side for zeroForOne)
    /// @param reserve1 Reserve of token1 (output side for zeroForOne)
    /// @param amountIn The input amount
    /// @param amountOut The output amount
    /// @param alpha Sigmoid steepness
    /// @param threshold Sigmoid transition point
    /// @return impactBps The price impact in basis points
    function getPriceImpact(
        uint256 reserve0,
        uint256 reserve1,
        uint256 amountIn,
        uint256 amountOut,
        uint256 alpha,
        uint256 threshold
    ) internal pure returns (uint256 impactBps) {
        if (reserve0 == 0 || reserve1 == 0) revert PriceMathZeroReserve();
        if (amountIn == 0) return 0;

        // Spot price before the trade
        uint256 priceBefore = getSpotPrice(reserve0, reserve1, alpha, threshold);

        // Effective price of the trade = amountOut / amountIn
        uint256 effectivePrice = FullMath.mulDiv(amountOut, WAD, amountIn);

        // Impact = (priceBefore - effectivePrice) / priceBefore * BPS
        if (effectivePrice >= priceBefore) {
            impactBps = 0;
        } else {
            impactBps = FullMath.mulDiv(priceBefore - effectivePrice, BPS, priceBefore);
        }
    }

    /// @notice Computes the effective price of a completed swap
    /// @param amountIn The amount of input token
    /// @param amountOut The amount of output token
    /// @return price The effective price in WAD
    function getEffectivePrice(
        uint256 amountIn,
        uint256 amountOut
    ) internal pure returns (uint256 price) {
        if (amountIn == 0) revert PriceMathZeroInput();
        price = FullMath.mulDiv(amountOut, WAD, amountIn);
    }

    /// @notice Converts a WAD price to Q64.96 sqrt price
    /// @param priceWad The price in WAD (1e18)
    /// @return sqrtPriceX96 The sqrt price in Q64.96 format
    function priceToSqrtPriceX96(uint256 priceWad) internal pure returns (uint160 sqrtPriceX96) {
        // sqrtPrice = sqrt(price) * 2^96
        // First compute sqrt in WAD space, then convert to Q96
        uint256 sqrtPriceWad = _sqrt(priceWad * WAD); // sqrt(price * 1e18) to maintain precision
        sqrtPriceX96 = uint160(FullMath.mulDiv(sqrtPriceWad, Q96, WAD));
    }

    /// @notice Converts a Q64.96 sqrt price to a WAD price
    /// @param sqrtPriceX96 The sqrt price in Q64.96
    /// @return priceWad The price in WAD
    function sqrtPriceX96ToPrice(uint160 sqrtPriceX96) internal pure returns (uint256 priceWad) {
        // price = (sqrtPrice / 2^96)^2 * WAD
        priceWad = FullMath.mulDiv(
            uint256(sqrtPriceX96) * uint256(sqrtPriceX96),
            WAD,
            Q96 * Q96
        );
    }

    /// @notice Computes the marginal price change per unit input
    /// @param reserve0 Reserve of token0
    /// @param reserve1 Reserve of token1
    /// @param alpha Sigmoid steepness
    /// @param threshold Sigmoid transition point
    /// @return sensitivity The price sensitivity (price change per WAD of input)
    function getPriceSensitivity(
        uint256 reserve0,
        uint256 reserve1,
        uint256 alpha,
        uint256 threshold
    ) internal pure returns (uint256 sensitivity) {
        if (reserve0 == 0 || reserve1 == 0) revert PriceMathZeroReserve();

        // Approximate by computing price change for a small input
        uint256 smallInput = reserve0 / 1000; // 0.1% of reserve
        if (smallInput == 0) smallInput = 1;

        uint256 priceBefore = getSpotPrice(reserve0, reserve1, alpha, threshold);
        uint256 priceAfter = getSpotPrice(reserve0 + smallInput, reserve1, alpha, threshold);

        if (priceAfter >= priceBefore) {
            sensitivity = 0;
        } else {
            sensitivity = FullMath.mulDiv(priceBefore - priceAfter, WAD, smallInput);
        }
    }

    /// @notice Integer square root using Babylonian method
    /// @param x The value to compute the square root of
    /// @return y The integer square root
    function _sqrt(uint256 x) internal pure returns (uint256 y) {
        if (x == 0) return 0;
        uint256 z = (x + 1) / 2;
        y = x;
        while (z < y) {
            y = z;
            z = (x / z + z) / 2;
        }
    }
}
