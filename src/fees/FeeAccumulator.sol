// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../libraries/FullMath.sol";

/// @title FeeAccumulator
/// @notice Per-position fee tracking using global fee growth accumulators
/// @dev Uses the Q128.128 fee-per-liquidity model (same as Uniswap V3):
///
///      On each swap:
///        feeGrowthGlobal += feeAmount * 2^128 / totalLiquidity
///
///      For a position:
///        feesOwed = liquidity * (feeGrowthInsideCurrent - feeGrowthInsideLast)
///
///      This model is gas-efficient because it only requires updating a single global
///      value per swap, and position fees are calculated lazily on collect.
library FeeAccumulator {
    uint256 internal constant Q128 = 1 << 128;

    /// @notice Updates the global fee growth with a new fee amount
    /// @param currentFeeGrowthX128 The current global fee growth (Q128.128)
    /// @param feeAmount The fee amount collected in this swap
    /// @param totalLiquidity The total active liquidity
    /// @return newFeeGrowthX128 The updated fee growth
    function accumulateFee(
        uint256 currentFeeGrowthX128,
        uint256 feeAmount,
        uint128 totalLiquidity
    ) internal pure returns (uint256 newFeeGrowthX128) {
        if (totalLiquidity == 0 || feeAmount == 0) {
            return currentFeeGrowthX128;
        }

        // feeGrowth += feeAmount * 2^128 / totalLiquidity
        uint256 feeGrowthDelta = FullMath.mulDiv(feeAmount, Q128, totalLiquidity);
        newFeeGrowthX128 = currentFeeGrowthX128 + feeGrowthDelta;
    }

    /// @notice Computes the fees owed to a position
    /// @param liquidity The position's liquidity
    /// @param feeGrowthInsideCurrentX128 Current fee growth inside the position's range
    /// @param feeGrowthInsideLastX128 Fee growth inside at last checkpoint
    /// @return tokensOwed The fee tokens owed to the position
    function computeFeesOwed(
        uint128 liquidity,
        uint256 feeGrowthInsideCurrentX128,
        uint256 feeGrowthInsideLastX128
    ) internal pure returns (uint128 tokensOwed) {
        // Unchecked because fee growth values can wrap around (by design)
        uint256 feeGrowthDelta;
        unchecked {
            feeGrowthDelta = feeGrowthInsideCurrentX128 - feeGrowthInsideLastX128;
        }

        tokensOwed = uint128(FullMath.mulDiv(feeGrowthDelta, liquidity, Q128));
    }

    /// @notice Splits a fee amount between protocol and LPs
    /// @param totalFee The total fee amount
    /// @param protocolFeePercent The protocol fee percentage (0-100)
    /// @return lpFee The LP portion
    /// @return protocolFee The protocol portion
    function splitFee(
        uint256 totalFee,
        uint8 protocolFeePercent
    ) internal pure returns (uint256 lpFee, uint256 protocolFee) {
        if (protocolFeePercent == 0) {
            return (totalFee, 0);
        }
        protocolFee = totalFee * protocolFeePercent / 100;
        lpFee = totalFee - protocolFee;
    }

    /// @notice Computes fee growth inside a tick range
    /// @dev Uses the "outside" convention where fee growth is relative to the tick
    /// @param feeGrowthGlobalX128 Global fee growth
    /// @param feeGrowthOutsideLowerX128 Fee growth outside the lower tick
    /// @param feeGrowthOutsideUpperX128 Fee growth outside the upper tick
    /// @param tickCurrent The current tick
    /// @param tickLower The lower tick
    /// @param tickUpper The upper tick
    /// @return feeGrowthInsideX128 The fee growth inside the range
    function computeFeeGrowthInside(
        uint256 feeGrowthGlobalX128,
        uint256 feeGrowthOutsideLowerX128,
        uint256 feeGrowthOutsideUpperX128,
        int24 tickCurrent,
        int24 tickLower,
        int24 tickUpper
    ) internal pure returns (uint256 feeGrowthInsideX128) {
        // Fee growth below lower tick
        uint256 feeGrowthBelowX128;
        if (tickCurrent >= tickLower) {
            feeGrowthBelowX128 = feeGrowthOutsideLowerX128;
        } else {
            feeGrowthBelowX128 = feeGrowthGlobalX128 - feeGrowthOutsideLowerX128;
        }

        // Fee growth above upper tick
        uint256 feeGrowthAboveX128;
        if (tickCurrent < tickUpper) {
            feeGrowthAboveX128 = feeGrowthOutsideUpperX128;
        } else {
            feeGrowthAboveX128 = feeGrowthGlobalX128 - feeGrowthOutsideUpperX128;
        }

        // Inside = global - below - above
        unchecked {
            feeGrowthInsideX128 = feeGrowthGlobalX128 - feeGrowthBelowX128 - feeGrowthAboveX128;
        }
    }
}
