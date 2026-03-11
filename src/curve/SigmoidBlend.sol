// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../libraries/FullMath.sol";
import "../libraries/FixedPointMath.sol";

/// @title SigmoidBlend
/// @notice Computes the sigmoid blending weight for the hybrid curve
/// @dev The sigmoid smoothly transitions the curve between constant-sum (w=1) and
///      constant-product (w=0) based on pool imbalance.
///
///      w(r) = 1 / (1 + exp(-alpha * (r - threshold)))
///
///      where r = min(x,y) / max(x,y) is the imbalance ratio.
///      The exp() function is implemented via Taylor series approximation.
library SigmoidBlend {
    using FullMath for uint256;

    /// @dev WAD precision (1e18 = 1.0)
    uint256 internal constant WAD = 1e18;
    /// @dev Half WAD for rounding
    uint256 internal constant HALF_WAD = 5e17;
    /// @dev Maximum exponent input to prevent overflow (e^20 is large enough)
    int256 internal constant MAX_EXP_INPUT = 20e18;
    /// @dev Minimum exponent input (e^-20 is essentially 0)
    int256 internal constant MIN_EXP_INPUT = -42e18;
    /// @dev Precision threshold — below this, treat as zero
    uint256 internal constant PRECISION_THRESHOLD = 1;

    error SigmoidZeroReserve();

    /// @notice Calculates the sigmoid blend weight for given reserves
    /// @dev w = WAD / (WAD + exp(-alpha * (ratio - threshold)))
    /// @param reserve0 The reserve of token0
    /// @param reserve1 The reserve of token1
    /// @param alpha The sigmoid steepness parameter (WAD precision, e.g., 10e18)
    /// @param threshold The transition point (WAD precision, e.g., 0.8e18 = 8e17)
    /// @return weight The blend weight in WAD (0 = pure constant-product, WAD = pure constant-sum)
    function calculateWeight(
        uint256 reserve0,
        uint256 reserve1,
        uint256 alpha,
        uint256 threshold
    ) internal pure returns (uint256 weight) {
        if (reserve0 == 0 || reserve1 == 0) revert SigmoidZeroReserve();

        // Step 1: Compute imbalance ratio r = min(r0, r1) / max(r0, r1)
        uint256 ratio = computeImbalanceRatio(reserve0, reserve1);

        // Step 2: Compute z = alpha * (ratio - threshold)
        // ratio and threshold are in WAD, alpha is in WAD
        // z needs to be in WAD
        int256 diff;
        if (ratio >= threshold) {
            diff = int256(FullMath.mulDiv(alpha, ratio - threshold, WAD));
        } else {
            diff = -int256(FullMath.mulDiv(alpha, threshold - ratio, WAD));
        }

        // Step 3: w = 1 / (1 + exp(-z))
        // Since we need exp(-z), negate diff
        int256 negZ = -diff;

        // Step 4: Compute exp(negZ) using Taylor series
        uint256 expResult = expWad(negZ);

        // Step 5: w = WAD * WAD / (WAD + expResult)
        if (expResult > type(uint256).max - WAD) {
            // exp is huge — weight approaches 0
            weight = 0;
        } else {
            weight = FullMath.mulDiv(WAD, WAD, WAD + expResult);
        }
    }

    /// @notice Computes the imbalance ratio r = min(a, b) / max(a, b)
    /// @param a First reserve
    /// @param b Second reserve
    /// @return ratio The ratio in WAD (0, WAD]
    function computeImbalanceRatio(uint256 a, uint256 b) internal pure returns (uint256 ratio) {
        if (a == 0 || b == 0) revert SigmoidZeroReserve();

        uint256 minVal = a < b ? a : b;
        uint256 maxVal = a > b ? a : b;

        ratio = FullMath.mulDiv(minVal, WAD, maxVal);
    }

    /// @notice Computes e^x where x is in WAD (1e18) precision
    /// @dev Uses Taylor series with 7 terms for |x| <= 20.
    ///      For large positive x, clamps to a large value.
    ///      For large negative x, returns 0.
    /// @param x The exponent in WAD precision
    /// @return result e^x in WAD precision
    function expWad(int256 x) internal pure returns (uint256 result) {
        // Clamp extreme values
        if (x <= MIN_EXP_INPUT) {
            return 0;
        }
        if (x >= MAX_EXP_INPUT) {
            // Return a very large number (but not max to avoid overflow in callers)
            return type(uint128).max;
        }

        // For negative x, compute exp(|x|) and then return WAD^2 / exp(|x|)
        bool isNegative = x < 0;
        uint256 absX;
        if (isNegative) {
            absX = uint256(-x);
        } else {
            absX = uint256(x);
        }

        // Taylor series: exp(x) = 1 + x + x^2/2! + x^3/3! + x^4/4! + x^5/5! + x^6/6! + x^7/7!
        // All arithmetic in WAD precision

        uint256 term = WAD; // x^0 / 0! = 1
        result = WAD; // Start with 1

        // Term 1: x^1 / 1!
        term = FullMath.mulDiv(term, absX, WAD);
        result += term;

        // Term 2: x^2 / 2!
        term = FullMath.mulDiv(term, absX, 2 * WAD);
        result += term;

        // Term 3: x^3 / 3!
        term = FullMath.mulDiv(term, absX, 3 * WAD);
        result += term;

        // Term 4: x^4 / 4!
        term = FullMath.mulDiv(term, absX, 4 * WAD);
        result += term;

        // Term 5: x^5 / 5!
        term = FullMath.mulDiv(term, absX, 5 * WAD);
        result += term;

        // Term 6: x^6 / 6!
        term = FullMath.mulDiv(term, absX, 6 * WAD);
        result += term;

        // Term 7: x^7 / 7!
        term = FullMath.mulDiv(term, absX, 7 * WAD);
        result += term;

        if (isNegative) {
            // exp(-x) = 1 / exp(x)
            // In WAD: exp(-x) = WAD * WAD / exp(x)
            if (result == 0) {
                result = type(uint128).max;
            } else {
                result = FullMath.mulDiv(WAD, WAD, result);
            }
        }
    }

    /// @notice Returns the derivative of the sigmoid at the current ratio
    /// @dev w'(r) = alpha * w * (1 - w)
    /// @param weight The current sigmoid weight (WAD)
    /// @param alpha The sigmoid steepness parameter (WAD)
    /// @return derivative The derivative in WAD
    function sigmoidDerivative(
        uint256 weight,
        uint256 alpha
    ) internal pure returns (uint256 derivative) {
        // w' = alpha * w * (1 - w) / WAD
        uint256 oneMinusW = WAD - weight;
        derivative = FullMath.mulDiv(alpha, FullMath.mulDiv(weight, oneMinusW, WAD), WAD);
    }

    /// @notice Validates sigmoid parameters are within safe ranges
    /// @param alpha The sigmoid steepness (WAD)
    /// @param threshold The transition point (WAD)
    /// @return valid Whether the parameters are valid
    function validateParams(uint256 alpha, uint256 threshold) internal pure returns (bool valid) {
        // Alpha must be between 1 and 50 (in WAD)
        if (alpha < 1e18 || alpha > 50e18) return false;
        // Threshold must be between 0.5 and 0.99 (in WAD)
        if (threshold < 5e17 || threshold > 99e16) return false;
        return true;
    }
}
