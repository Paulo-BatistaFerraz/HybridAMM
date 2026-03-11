// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../interfaces/IHybridPool.sol";
import "../libraries/FullMath.sol";
import "../curve/TickMath.sol";

/// @title OracleLib
/// @notice TWAP calculation and consultation utilities
/// @dev Provides helper functions for computing time-weighted average prices from pool observations.
///      Uses geometric mean (via tick arithmetic) which is more manipulation-resistant than arithmetic mean.
library OracleLib {
    uint256 internal constant WAD = 1e18;

    error OracleLibInvalidPeriod();
    error OracleLibInsufficientHistory();

    /// @notice Consults the pool oracle for a TWAP
    /// @param pool The pool address
    /// @param period The time period in seconds
    /// @return arithmeticMeanTick The time-weighted average tick
    /// @return harmonicMeanLiquidity The harmonic mean liquidity over the period
    function consult(
        address pool,
        uint32 period
    ) internal view returns (int24 arithmeticMeanTick, uint128 harmonicMeanLiquidity) {
        if (period == 0) revert OracleLibInvalidPeriod();

        uint32[] memory secondsAgos = new uint32[](2);
        secondsAgos[0] = period;
        secondsAgos[1] = 0;

        (int56[] memory tickCumulatives, uint160[] memory secondsPerLiquidityCumulativeX128s) =
            IHybridPool(pool).observe(secondsAgos);

        int56 tickCumulativesDelta = tickCumulatives[1] - tickCumulatives[0];
        uint160 secondsPerLiquidityCumulativesDelta =
            secondsPerLiquidityCumulativeX128s[1] - secondsPerLiquidityCumulativeX128s[0];

        // Arithmetic mean tick (used for geometric mean price)
        arithmeticMeanTick = int24(tickCumulativesDelta / int56(int32(period)));

        // Round to negative infinity (consistent with Uniswap V3)
        if (tickCumulativesDelta < 0 && (tickCumulativesDelta % int56(int32(period)) != 0)) {
            arithmeticMeanTick--;
        }

        // Harmonic mean liquidity
        // harmonicMeanLiquidity = period * 2^128 / secondsPerLiquidityDelta
        if (secondsPerLiquidityCumulativesDelta > 0) {
            harmonicMeanLiquidity = uint128(
                (uint256(period) << 128) / uint256(secondsPerLiquidityCumulativesDelta)
            );
        }
    }

    /// @notice Gets a quote amount at a given tick
    /// @dev Computes price = 1.0001^tick and applies it to the base amount
    /// @param tick The tick to price at
    /// @param baseAmount The amount of base token
    /// @param baseToken The base token address
    /// @param quoteToken The quote token address
    /// @param token0 The pool's token0 address
    /// @return quoteAmount The equivalent amount in quote token
    function getQuoteAtTick(
        int24 tick,
        uint256 baseAmount,
        address baseToken,
        address quoteToken,
        address token0
    ) internal pure returns (uint256 quoteAmount) {
        uint160 sqrtRatioX96 = TickMath.getSqrtRatioAtTick(tick);

        // price = sqrtRatio^2 / 2^192
        if (sqrtRatioX96 <= type(uint128).max) {
            uint256 ratioX192 = uint256(sqrtRatioX96) * sqrtRatioX96;
            quoteAmount = baseToken < quoteToken
                ? FullMath.mulDiv(ratioX192, baseAmount, 1 << 192)
                : FullMath.mulDiv(1 << 192, baseAmount, ratioX192);
        } else {
            uint256 ratioX128 = FullMath.mulDiv(sqrtRatioX96, sqrtRatioX96, 1 << 64);
            quoteAmount = baseToken < quoteToken
                ? FullMath.mulDiv(ratioX128, baseAmount, 1 << 128)
                : FullMath.mulDiv(1 << 128, baseAmount, ratioX128);
        }
    }

    /// @notice Returns the TWAP price as a WAD value
    /// @param pool The pool address
    /// @param period The time period in seconds
    /// @param token0 The pool's token0
    /// @param token1 The pool's token1
    /// @return priceWad The TWAP price of token0 in terms of token1 (WAD)
    function getTWAPPrice(
        address pool,
        uint32 period,
        address token0,
        address token1
    ) internal view returns (uint256 priceWad) {
        (int24 meanTick,) = consult(pool, period);
        // Convert tick to price: price = 1.0001^tick
        // getQuoteAtTick with 1e18 base gives us WAD price
        priceWad = getQuoteAtTick(meanTick, WAD, token0, token1, token0);
    }

    /// @notice Checks if the oracle has sufficient history for a given period
    /// @param pool The pool address
    /// @param period The desired TWAP period
    /// @return sufficient Whether the oracle has enough history
    function hasHistory(address pool, uint32 period) internal view returns (bool sufficient) {
        try IHybridPool(pool).observe(new uint32[](1)) {
            // If observe doesn't revert with period = 0, we have at least one observation
            uint32[] memory secondsAgos = new uint32[](1);
            secondsAgos[0] = period;
            try IHybridPool(pool).observe(secondsAgos) {
                sufficient = true;
            } catch {
                sufficient = false;
            }
        } catch {
            sufficient = false;
        }
    }
}
