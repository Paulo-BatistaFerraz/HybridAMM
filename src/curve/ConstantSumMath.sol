// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title ConstantSumMath
/// @notice Pure constant-sum (x + y = k) swap math
/// @dev Implements 1:1 swap math. The key danger is that reserves can be fully drained,
///      which is why the hybrid curve blends away from constant-sum when the pool is imbalanced.
library ConstantSumMath {
    uint256 internal constant WAD = 1e18;

    error ConstantSumInsufficientReserve();
    error ConstantSumZeroAmount();
    error ConstantSumZeroReserve();

    /// @notice Computes the output amount for a given input using x+y=k
    /// @dev In a constant-sum AMM, 1 unit in = 1 unit out (1:1 swap).
    ///      The output is capped at the available reserve.
    /// @param reserveOut The reserve of the output token
    /// @param amountIn The input amount
    /// @return amountOut The output amount (min of amountIn and reserveOut)
    function getAmountOut(
        uint256 reserveOut,
        uint256 amountIn
    ) internal pure returns (uint256 amountOut) {
        if (amountIn == 0) revert ConstantSumZeroAmount();

        // 1:1 exchange, but cannot exceed available reserve
        amountOut = amountIn;
        if (amountOut > reserveOut) {
            // Cap at reserve — this is exactly why pure constant-sum is dangerous
            // The hybrid curve blends away from this behavior when reserves get imbalanced
            amountOut = reserveOut;
        }
    }

    /// @notice Computes the input amount required for a desired output using x+y=k
    /// @dev In constant-sum: amountIn = amountOut (1:1)
    /// @param reserveOut The reserve of the output token
    /// @param amountOut The desired output amount
    /// @return amountIn The required input amount (same as amountOut for constant-sum)
    function getAmountIn(
        uint256 reserveOut,
        uint256 amountOut
    ) internal pure returns (uint256 amountIn) {
        if (amountOut == 0) revert ConstantSumZeroAmount();
        if (amountOut > reserveOut) revert ConstantSumInsufficientReserve();

        // 1:1 exchange
        amountIn = amountOut;
    }

    /// @notice Computes the constant-sum invariant k = x + y
    /// @param reserve0 The reserve of token0
    /// @param reserve1 The reserve of token1
    /// @return k The invariant value
    function computeK(uint256 reserve0, uint256 reserve1) internal pure returns (uint256 k) {
        k = reserve0 + reserve1;
    }

    /// @notice Returns the spot price (always 1.0 for constant-sum)
    /// @dev The constant-sum curve always has a 1:1 price by definition
    /// @return price The spot price in WAD (always 1e18)
    function getSpotPrice() internal pure returns (uint256 price) {
        price = WAD;
    }

    /// @notice Returns the price impact (always 0 for constant-sum, unless draining)
    /// @param reserveOut The reserve of the output token
    /// @param amountIn The input amount
    /// @return impactBps The price impact in BPS
    function getPriceImpact(
        uint256 reserveOut,
        uint256 amountIn
    ) internal pure returns (uint256 impactBps) {
        // Constant-sum has zero price impact within its valid range
        // It only "fails" when you try to drain past reserveOut
        if (amountIn <= reserveOut) {
            impactBps = 0;
        } else {
            // If trying to swap more than reserve, the effective price is worse
            // because you only get reserveOut for amountIn
            // impact = 1 - reserveOut / amountIn
            impactBps = ((amountIn - reserveOut) * 10000) / amountIn;
        }
    }

    /// @notice Verifies the constant-sum invariant holds after a swap
    /// @param r0Before Reserve0 before
    /// @param r1Before Reserve1 before
    /// @param r0After Reserve0 after
    /// @param r1After Reserve1 after
    /// @return valid Whether k_after >= k_before
    function verifyInvariant(
        uint256 r0Before,
        uint256 r1Before,
        uint256 r0After,
        uint256 r1After
    ) internal pure returns (bool valid) {
        uint256 kBefore = computeK(r0Before, r1Before);
        uint256 kAfter = computeK(r0After, r1After);
        // Sum should be at least as large (fees add to it)
        valid = kAfter >= kBefore;
    }

    /// @notice Checks if a swap would fully drain the output reserve
    /// @param reserveOut The reserve of the output token
    /// @param amountIn The input amount
    /// @return wouldDrain Whether the swap would drain the reserve
    function wouldDrain(
        uint256 reserveOut,
        uint256 amountIn
    ) internal pure returns (bool) {
        return amountIn >= reserveOut;
    }
}
