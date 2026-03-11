// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../libraries/FullMath.sol";
import "../libraries/FixedPointMath.sol";
import "./ConstantProductMath.sol";
import "./ConstantSumMath.sol";
import "./SigmoidBlend.sol";
import "./InvariantCalculator.sol";

/// @title SwapMath
/// @notice Full swap math including fees, hybrid curve output, and reserve updates
/// @dev This library combines the curve math with fee calculation to produce
///      the complete swap result used by the pool contract.
library SwapMath {
    using FullMath for uint256;

    uint256 internal constant WAD = 1e18;
    /// @dev Fee denominator (1_000_000 = 100%, so 3000 = 0.3%)
    uint256 internal constant FEE_DENOMINATOR = 1_000_000;

    error SwapMathZeroAmount();
    error SwapMathZeroReserve();
    error SwapMathInsufficientOutput();
    error SwapMathExcessiveInput();

    /// @notice Result of a swap step computation
    struct SwapStepResult {
        /// @dev The output amount after fee
        uint256 amountOut;
        /// @dev The fee amount taken from input
        uint256 feeAmount;
        /// @dev The new input reserve after swap
        uint256 newReserveIn;
        /// @dev The new output reserve after swap
        uint256 newReserveOut;
        /// @dev The blend weight after swap
        uint256 newWeight;
    }

    /// @notice Computes a complete swap step including fee deduction
    /// @dev Flow: deduct fee → calculate hybrid curve output → update reserves
    /// @param reserveIn Current input token reserve
    /// @param reserveOut Current output token reserve
    /// @param amountIn The raw input amount (before fee)
    /// @param feeBps The fee in basis points (1 BPS = 0.01% = 100 in FEE_DENOMINATOR)
    /// @param alpha Sigmoid steepness
    /// @param threshold Sigmoid transition point
    /// @return result The complete swap step result
    function computeSwapStep(
        uint256 reserveIn,
        uint256 reserveOut,
        uint256 amountIn,
        uint256 feeBps,
        uint256 alpha,
        uint256 threshold
    ) internal pure returns (SwapStepResult memory result) {
        if (amountIn == 0) revert SwapMathZeroAmount();
        if (reserveIn == 0 || reserveOut == 0) revert SwapMathZeroReserve();

        // Step 1: Deduct fee from input
        result.feeAmount = FullMath.mulDiv(amountIn, feeBps, FEE_DENOMINATOR);
        uint256 amountInAfterFee = amountIn - result.feeAmount;

        if (amountInAfterFee == 0) {
            // Entire amount was fee
            result.amountOut = 0;
            result.newReserveIn = reserveIn + amountIn;
            result.newReserveOut = reserveOut;
            result.newWeight = SigmoidBlend.calculateWeight(result.newReserveIn, result.newReserveOut, alpha, threshold);
            return result;
        }

        // Step 2: Compute blend weight
        uint256 weight = SigmoidBlend.calculateWeight(reserveIn, reserveOut, alpha, threshold);

        // Step 3: Compute constant-sum output
        uint256 sumOut = amountInAfterFee;
        if (sumOut > reserveOut - 1) {
            sumOut = reserveOut - 1;
        }

        // Step 4: Compute constant-product output
        uint256 productOut = FullMath.mulDiv(reserveOut, amountInAfterFee, reserveIn + amountInAfterFee);
        if (productOut >= reserveOut) {
            productOut = reserveOut - 1;
        }

        // Step 5: Blend
        uint256 weightedSum = FullMath.mulDiv(weight, sumOut, WAD);
        uint256 weightedProduct = FullMath.mulDiv(WAD - weight, productOut, WAD);
        result.amountOut = weightedSum + weightedProduct;

        // Safety: output cannot exceed reserveOut - 1
        if (result.amountOut >= reserveOut) {
            result.amountOut = reserveOut - 1;
        }

        // Step 6: Update reserves
        // Fee stays in the pool (added to reserveIn), increasing the invariant
        result.newReserveIn = reserveIn + amountIn;
        result.newReserveOut = reserveOut - result.amountOut;
        result.newWeight = SigmoidBlend.calculateWeight(result.newReserveIn, result.newReserveOut, alpha, threshold);
    }

    /// @notice Computes an exact-output swap step (find input for desired output)
    /// @param reserveIn Current input reserve
    /// @param reserveOut Current output reserve
    /// @param amountOut The desired output amount
    /// @param feeBps The fee in basis points
    /// @param alpha Sigmoid steepness
    /// @param threshold Sigmoid transition point
    /// @return amountIn The required input amount (including fee)
    /// @return feeAmount The fee portion of the input
    function computeSwapStepExactOutput(
        uint256 reserveIn,
        uint256 reserveOut,
        uint256 amountOut,
        uint256 feeBps,
        uint256 alpha,
        uint256 threshold
    ) internal pure returns (uint256 amountIn, uint256 feeAmount) {
        if (amountOut == 0) revert SwapMathZeroAmount();
        if (reserveIn == 0 || reserveOut == 0) revert SwapMathZeroReserve();
        if (amountOut >= reserveOut) revert SwapMathInsufficientOutput();

        // Get blend weight
        uint256 weight = SigmoidBlend.calculateWeight(reserveIn, reserveOut, alpha, threshold);

        // Constant-sum: input = output (1:1)
        uint256 sumIn = amountOut;

        // Constant-product: input = reserveIn * amountOut / (reserveOut - amountOut) + 1
        uint256 productIn = FullMath.mulDivRoundingUp(reserveIn, amountOut, reserveOut - amountOut);

        // Blend inputs
        uint256 amountInBeforeFee = FullMath.mulDiv(weight, sumIn, WAD)
            + FullMath.mulDivRoundingUp(WAD - weight, productIn, WAD);

        // Add fee: amountIn = amountInBeforeFee * FEE_DENOMINATOR / (FEE_DENOMINATOR - feeBps)
        amountIn = FullMath.mulDivRoundingUp(
            amountInBeforeFee,
            FEE_DENOMINATOR,
            FEE_DENOMINATOR - feeBps
        );

        feeAmount = amountIn - amountInBeforeFee;
    }

    /// @notice Computes the effective price of a swap (output per input)
    /// @param amountIn The input amount
    /// @param amountOut The output amount
    /// @return price The effective price in WAD
    function getEffectivePrice(
        uint256 amountIn,
        uint256 amountOut
    ) internal pure returns (uint256 price) {
        if (amountIn == 0) return 0;
        price = FullMath.mulDiv(amountOut, WAD, amountIn);
    }

    /// @notice Computes the maximum output possible for a given reserve configuration
    /// @param reserveOut The output token reserve
    /// @return maxOutput The maximum possible output (reserveOut - 1)
    function getMaxOutput(uint256 reserveOut) internal pure returns (uint256 maxOutput) {
        if (reserveOut == 0) return 0;
        maxOutput = reserveOut - 1;
    }

    /// @notice Computes fee amount from a gross amount
    /// @param amount The gross amount
    /// @param feeBps The fee in basis points
    /// @return fee The fee amount
    function computeFee(uint256 amount, uint256 feeBps) internal pure returns (uint256 fee) {
        fee = FullMath.mulDiv(amount, feeBps, FEE_DENOMINATOR);
    }

    /// @notice Computes the amount before fee that would result in a given amount after fee
    /// @param amountAfterFee The desired amount after fee deduction
    /// @param feeBps The fee in basis points
    /// @return amountBeforeFee The gross amount needed
    function computeAmountBeforeFee(
        uint256 amountAfterFee,
        uint256 feeBps
    ) internal pure returns (uint256 amountBeforeFee) {
        amountBeforeFee = FullMath.mulDivRoundingUp(
            amountAfterFee,
            FEE_DENOMINATOR,
            FEE_DENOMINATOR - feeBps
        );
    }
}
