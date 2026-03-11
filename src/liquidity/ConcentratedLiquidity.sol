// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../libraries/FullMath.sol";
import "../libraries/LiquidityMath.sol";
import "../libraries/TickBitmap.sol";
import "../libraries/SqrtPriceMath.sol";
import "../curve/TickMath.sol";

/// @title ConcentratedLiquidity
/// @notice Tick-based concentrated liquidity position management
/// @dev Manages the tick state for concentrated liquidity. LPs provide liquidity within
///      specific tick ranges [tickLower, tickUpper]. When the price crosses an initialized
///      tick, active liquidity is updated. Uses a tick bitmap for efficient next-tick lookup.
library ConcentratedLiquidity {
    using TickBitmap for mapping(int16 => uint256);

    uint256 internal constant Q128 = 1 << 128;

    error ConcentratedLiquidityInvalidRange();
    error ConcentratedLiquidityMaxLiquidityExceeded();
    error ConcentratedLiquidityInsufficientLiquidity();

    /// @notice Tick info stored per initialized tick
    struct TickData {
        uint128 liquidityGross;
        int128 liquidityNet;
        uint256 feeGrowthOutside0X128;
        uint256 feeGrowthOutside1X128;
        int56 tickCumulativeOutside;
        uint160 secondsPerLiquidityOutsideX128;
        uint32 secondsOutside;
        bool initialized;
    }

    /// @notice Updates a tick with a liquidity delta
    /// @param self The tick data mapping
    /// @param tick The tick to update
    /// @param tickCurrent The current pool tick
    /// @param liquidityDelta The amount to add/remove
    /// @param feeGrowthGlobal0X128 Global fee growth token0
    /// @param feeGrowthGlobal1X128 Global fee growth token1
    /// @param secondsPerLiquidityCumulativeX128 Current seconds per liquidity
    /// @param tickCumulative Current tick cumulative
    /// @param time Current block timestamp
    /// @param isLower Whether this is the lower tick of the range
    /// @param maxLiquidity Maximum liquidity per tick
    /// @return flipped Whether the tick was flipped from initialized to uninitialized or vice versa
    function updateTick(
        mapping(int24 => TickData) storage self,
        int24 tick,
        int24 tickCurrent,
        int128 liquidityDelta,
        uint256 feeGrowthGlobal0X128,
        uint256 feeGrowthGlobal1X128,
        uint160 secondsPerLiquidityCumulativeX128,
        int56 tickCumulative,
        uint32 time,
        bool isLower,
        uint128 maxLiquidity
    ) internal returns (bool flipped) {
        TickData storage info = self[tick];
        uint128 liquidityGrossBefore = info.liquidityGross;
        uint128 liquidityGrossAfter = LiquidityMath.addDelta(liquidityGrossBefore, liquidityDelta);

        if (liquidityGrossAfter > maxLiquidity) revert ConcentratedLiquidityMaxLiquidityExceeded();

        flipped = (liquidityGrossAfter == 0) != (liquidityGrossBefore == 0);

        if (liquidityGrossBefore == 0) {
            // Initialize the tick
            if (tick <= tickCurrent) {
                info.feeGrowthOutside0X128 = feeGrowthGlobal0X128;
                info.feeGrowthOutside1X128 = feeGrowthGlobal1X128;
                info.secondsPerLiquidityOutsideX128 = secondsPerLiquidityCumulativeX128;
                info.tickCumulativeOutside = tickCumulative;
                info.secondsOutside = time;
            }
            info.initialized = true;
        }

        info.liquidityGross = liquidityGrossAfter;
        // For lower ticks, liquidityNet is added; for upper ticks, subtracted
        info.liquidityNet = isLower
            ? info.liquidityNet + liquidityDelta
            : info.liquidityNet - liquidityDelta;
    }

    /// @notice Processes a tick crossing during a swap
    /// @param self The tick data mapping
    /// @param tick The tick being crossed
    /// @param feeGrowthGlobal0X128 Global fee growth token0
    /// @param feeGrowthGlobal1X128 Global fee growth token1
    /// @param secondsPerLiquidityCumulativeX128 Current seconds per liquidity
    /// @param tickCumulative Current tick cumulative
    /// @param time Current block timestamp
    /// @return liquidityNet The net liquidity change when crossing this tick
    function crossTick(
        mapping(int24 => TickData) storage self,
        int24 tick,
        uint256 feeGrowthGlobal0X128,
        uint256 feeGrowthGlobal1X128,
        uint160 secondsPerLiquidityCumulativeX128,
        int56 tickCumulative,
        uint32 time
    ) internal returns (int128 liquidityNet) {
        TickData storage info = self[tick];

        // Flip the "outside" values to reflect the new side
        info.feeGrowthOutside0X128 = feeGrowthGlobal0X128 - info.feeGrowthOutside0X128;
        info.feeGrowthOutside1X128 = feeGrowthGlobal1X128 - info.feeGrowthOutside1X128;
        info.secondsPerLiquidityOutsideX128 = secondsPerLiquidityCumulativeX128 - info.secondsPerLiquidityOutsideX128;
        info.tickCumulativeOutside = tickCumulative - info.tickCumulativeOutside;
        info.secondsOutside = time - info.secondsOutside;

        liquidityNet = info.liquidityNet;
    }

    /// @notice Calculates the amounts of tokens needed for a position
    /// @param sqrtPriceX96 Current sqrt price
    /// @param tickLower Lower tick of the position
    /// @param tickUpper Upper tick of the position
    /// @param liquidityAmount Amount of liquidity to add
    /// @return amount0 Token0 amount needed
    /// @return amount1 Token1 amount needed
    function getAmountsForLiquidity(
        uint160 sqrtPriceX96,
        int24 tickLower,
        int24 tickUpper,
        uint128 liquidityAmount
    ) internal pure returns (uint256 amount0, uint256 amount1) {
        if (tickLower >= tickUpper) revert ConcentratedLiquidityInvalidRange();

        uint160 sqrtRatioAX96 = TickMath.getSqrtRatioAtTick(tickLower);
        uint160 sqrtRatioBX96 = TickMath.getSqrtRatioAtTick(tickUpper);

        int24 tickCurrent = TickMath.getTickAtSqrtRatio(sqrtPriceX96);

        if (tickCurrent < tickLower) {
            amount0 = SqrtPriceMath.getAmount0Delta(sqrtRatioAX96, sqrtRatioBX96, liquidityAmount, true);
        } else if (tickCurrent < tickUpper) {
            amount0 = SqrtPriceMath.getAmount0Delta(sqrtPriceX96, sqrtRatioBX96, liquidityAmount, true);
            amount1 = SqrtPriceMath.getAmount1Delta(sqrtRatioAX96, sqrtPriceX96, liquidityAmount, true);
        } else {
            amount1 = SqrtPriceMath.getAmount1Delta(sqrtRatioAX96, sqrtRatioBX96, liquidityAmount, true);
        }
    }

    /// @notice Gets fee growth inside a tick range
    /// @param self The tick data mapping
    /// @param tickLower Lower tick
    /// @param tickUpper Upper tick
    /// @param tickCurrent Current pool tick
    /// @param feeGrowthGlobal0X128 Global fee growth token0
    /// @param feeGrowthGlobal1X128 Global fee growth token1
    /// @return feeGrowthInside0X128 Fee growth inside for token0
    /// @return feeGrowthInside1X128 Fee growth inside for token1
    function getFeeGrowthInside(
        mapping(int24 => TickData) storage self,
        int24 tickLower,
        int24 tickUpper,
        int24 tickCurrent,
        uint256 feeGrowthGlobal0X128,
        uint256 feeGrowthGlobal1X128
    ) internal view returns (uint256 feeGrowthInside0X128, uint256 feeGrowthInside1X128) {
        TickData storage lower = self[tickLower];
        TickData storage upper = self[tickUpper];

        uint256 feeGrowthBelow0X128;
        uint256 feeGrowthBelow1X128;
        if (tickCurrent >= tickLower) {
            feeGrowthBelow0X128 = lower.feeGrowthOutside0X128;
            feeGrowthBelow1X128 = lower.feeGrowthOutside1X128;
        } else {
            feeGrowthBelow0X128 = feeGrowthGlobal0X128 - lower.feeGrowthOutside0X128;
            feeGrowthBelow1X128 = feeGrowthGlobal1X128 - lower.feeGrowthOutside1X128;
        }

        uint256 feeGrowthAbove0X128;
        uint256 feeGrowthAbove1X128;
        if (tickCurrent < tickUpper) {
            feeGrowthAbove0X128 = upper.feeGrowthOutside0X128;
            feeGrowthAbove1X128 = upper.feeGrowthOutside1X128;
        } else {
            feeGrowthAbove0X128 = feeGrowthGlobal0X128 - upper.feeGrowthOutside0X128;
            feeGrowthAbove1X128 = feeGrowthGlobal1X128 - upper.feeGrowthOutside1X128;
        }

        unchecked {
            feeGrowthInside0X128 = feeGrowthGlobal0X128 - feeGrowthBelow0X128 - feeGrowthAbove0X128;
            feeGrowthInside1X128 = feeGrowthGlobal1X128 - feeGrowthBelow1X128 - feeGrowthAbove1X128;
        }
    }
}
