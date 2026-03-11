// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../libraries/FullMath.sol";
import "./SigmoidBlend.sol";

/// @title InvariantCalculator
/// @notice Computes and validates the hybrid curve invariant K
/// @dev K = w * (x + y) + (1 - w) * (x * y / PRECISION)
///      The invariant must never decrease after a swap (fees add to it).
///      A 1-wei tolerance is allowed for rounding errors.
library InvariantCalculator {
    using FullMath for uint256;

    uint256 internal constant WAD = 1e18;
    /// @dev Tolerance for invariant validation (accounts for rounding)
    uint256 internal constant INVARIANT_TOLERANCE = 2;

    error InvariantViolation(uint256 kBefore, uint256 kAfter);

    /// @notice Computes the hybrid invariant K for given reserves and weight
    /// @dev K = w * (r0 + r1) + (1 - w) * (r0 * r1 / WAD)
    /// @param reserve0 The reserve of token0
    /// @param reserve1 The reserve of token1
    /// @param weight The sigmoid blend weight (WAD precision)
    /// @return k The hybrid invariant value
    function computeHybridK(
        uint256 reserve0,
        uint256 reserve1,
        uint256 weight
    ) internal pure returns (uint256 k) {
        // Sum component: w * (r0 + r1)
        uint256 sumComponent = FullMath.mulDiv(weight, reserve0 + reserve1, WAD);

        // Product component: (1 - w) * (r0 * r1 / WAD)
        uint256 oneMinusW = WAD - weight;
        uint256 product = FullMath.mulDiv(reserve0, reserve1, WAD);
        uint256 productComponent = FullMath.mulDiv(oneMinusW, product, WAD);

        k = sumComponent + productComponent;
    }

    /// @notice Validates that the invariant holds after a swap
    /// @dev Ensures K_after >= K_before - TOLERANCE
    /// @param r0Before Reserve0 before the swap
    /// @param r1Before Reserve1 before the swap
    /// @param r0After Reserve0 after the swap
    /// @param r1After Reserve1 after the swap
    /// @param alpha The sigmoid steepness parameter
    /// @param threshold The sigmoid transition point
    /// @return valid Whether the invariant is maintained
    function validateSwap(
        uint256 r0Before,
        uint256 r1Before,
        uint256 r0After,
        uint256 r1After,
        uint256 alpha,
        uint256 threshold
    ) internal pure returns (bool valid) {
        // Compute weights before and after
        uint256 wBefore = SigmoidBlend.calculateWeight(r0Before, r1Before, alpha, threshold);
        uint256 wAfter = SigmoidBlend.calculateWeight(r0After, r1After, alpha, threshold);

        // Compute invariants
        uint256 kBefore = computeHybridK(r0Before, r1Before, wBefore);
        uint256 kAfter = computeHybridK(r0After, r1After, wAfter);

        // K must not decrease (tolerance for rounding)
        if (kAfter + INVARIANT_TOLERANCE >= kBefore) {
            valid = true;
        } else {
            valid = false;
        }
    }

    /// @notice Strictly validates swap and reverts if invariant is violated
    /// @param r0Before Reserve0 before
    /// @param r1Before Reserve1 before
    /// @param r0After Reserve0 after
    /// @param r1After Reserve1 after
    /// @param alpha Sigmoid steepness
    /// @param threshold Sigmoid transition point
    function enforceInvariant(
        uint256 r0Before,
        uint256 r1Before,
        uint256 r0After,
        uint256 r1After,
        uint256 alpha,
        uint256 threshold
    ) internal pure {
        uint256 wBefore = SigmoidBlend.calculateWeight(r0Before, r1Before, alpha, threshold);
        uint256 wAfter = SigmoidBlend.calculateWeight(r0After, r1After, alpha, threshold);

        uint256 kBefore = computeHybridK(r0Before, r1Before, wBefore);
        uint256 kAfter = computeHybridK(r0After, r1After, wAfter);

        if (kAfter + INVARIANT_TOLERANCE < kBefore) {
            revert InvariantViolation(kBefore, kAfter);
        }
    }

    /// @notice Computes how much the invariant changed
    /// @param r0Before Reserve0 before
    /// @param r1Before Reserve1 before
    /// @param r0After Reserve0 after
    /// @param r1After Reserve1 after
    /// @param alpha Sigmoid steepness
    /// @param threshold Sigmoid transition point
    /// @return delta The change in K (positive = increase)
    /// @return increased Whether K increased
    function invariantDelta(
        uint256 r0Before,
        uint256 r1Before,
        uint256 r0After,
        uint256 r1After,
        uint256 alpha,
        uint256 threshold
    ) internal pure returns (uint256 delta, bool increased) {
        uint256 wBefore = SigmoidBlend.calculateWeight(r0Before, r1Before, alpha, threshold);
        uint256 wAfter = SigmoidBlend.calculateWeight(r0After, r1After, alpha, threshold);

        uint256 kBefore = computeHybridK(r0Before, r1Before, wBefore);
        uint256 kAfter = computeHybridK(r0After, r1After, wAfter);

        if (kAfter >= kBefore) {
            delta = kAfter - kBefore;
            increased = true;
        } else {
            delta = kBefore - kAfter;
            increased = false;
        }
    }

    /// @notice Estimates the output amount that would maintain the invariant (no fee)
    /// @dev Useful for computing the theoretical no-fee output
    /// @param reserveIn Current input reserve
    /// @param reserveOut Current output reserve
    /// @param amountIn Input amount
    /// @param weight Current blend weight
    /// @return maxOut The maximum output that maintains the invariant
    function estimateMaxOutput(
        uint256 reserveIn,
        uint256 reserveOut,
        uint256 amountIn,
        uint256 weight
    ) internal pure returns (uint256 maxOut) {
        uint256 kBefore = computeHybridK(reserveIn, reserveOut, weight);

        // Binary search for the largest output that maintains K
        uint256 lo = 0;
        uint256 hi = reserveOut > amountIn ? amountIn : reserveOut - 1;
        if (hi == 0) return 0;

        while (lo < hi) {
            uint256 mid = (lo + hi + 1) / 2;
            uint256 newRIn = reserveIn + amountIn;
            uint256 newROut = reserveOut - mid;

            if (newROut == 0) {
                hi = mid - 1;
                continue;
            }

            // Recalculate weight for new reserves
            uint256 newWeight;
            uint256 minVal = newRIn < newROut ? newRIn : newROut;
            uint256 maxVal = newRIn > newROut ? newRIn : newROut;
            uint256 ratio = FullMath.mulDiv(minVal, WAD, maxVal);

            // Simple weight approximation using same alpha/threshold assumption
            // For exact calculation, caller should use SigmoidBlend.calculateWeight
            newWeight = weight; // Approximate with current weight for binary search

            uint256 kAfter = computeHybridK(newRIn, newROut, newWeight);

            if (kAfter + INVARIANT_TOLERANCE >= kBefore) {
                lo = mid;
            } else {
                hi = mid - 1;
            }
        }

        maxOut = lo;
    }
}
