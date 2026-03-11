// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../../src/curve/HybridCurve.sol";
import "../../src/curve/ConstantSumMath.sol";
import "../../src/curve/ConstantProductMath.sol";
import "../../src/curve/SigmoidBlend.sol";
import "../../src/libraries/FullMath.sol";

/// @title VsConstantSumTest
/// @notice Differential test: compare our curve vs x+y=k at perfect balance
/// @dev When the pool is perfectly balanced, the sigmoid weight approaches 1,
///      meaning the hybrid curve should behave almost identically to constant-sum.
///      This test verifies that convergence and ensures the hybrid curve retains
///      safety properties that pure constant-sum lacks.
contract VsConstantSumTest is Test {
    HybridCurve public curve;
    HybridCurve public curveHighAlpha;

    uint256 constant WAD = 1e18;

    function setUp() public {
        curve = new HybridCurve(10e18, 8e17);       // alpha=10, threshold=0.8
        curveHighAlpha = new HybridCurve(50e18, 8e17); // alpha=50, threshold=0.8 (sharper transition)
    }

    /// @notice At perfect balance, hybrid output should approach constant-sum (1:1)
    function test_perfectBalance_approachesConstantSum() public view {
        uint256 reserve = 10_000e18;
        uint256 amountIn = 100e18;

        // Hybrid output
        (uint256 hybridOut,) = curve.getAmountOut(reserve, reserve, amountIn);

        // Constant-sum output: amountOut = amountIn (1:1)
        uint256 csOut = ConstantSumMath.getAmountOut(amountIn, reserve);

        // Weight should be high at perfect balance
        uint256 weight = curve.getWeight(reserve, reserve);
        assertGt(weight, 8e17, "Weight should be > 0.8 at perfect balance");

        // Hybrid should be close to constant-sum (within 20%)
        // The difference comes from the (1-w)*product component
        uint256 diff = csOut > hybridOut ? csOut - hybridOut : hybridOut - csOut;
        uint256 relativeDiff = FullMath.mulDiv(diff, 10000, csOut);
        assertLt(relativeDiff, 2000, "Hybrid should be within 20% of constant-sum at balance");
    }

    /// @notice With very high alpha, transition is sharper — even closer to constant-sum
    function test_highAlpha_closerToConstantSum() public view {
        uint256 reserve = 10_000e18;
        uint256 amountIn = 100e18;

        // Standard alpha
        (uint256 standardOut,) = curve.getAmountOut(reserve, reserve, amountIn);

        // High alpha
        (uint256 highAlphaOut,) = curveHighAlpha.getAmountOut(reserve, reserve, amountIn);

        // Constant-sum output
        uint256 csOut = ConstantSumMath.getAmountOut(amountIn, reserve);

        // High alpha should be closer to constant-sum
        uint256 standardDiff = csOut > standardOut ? csOut - standardOut : standardOut - csOut;
        uint256 highAlphaDiff = csOut > highAlphaOut ? csOut - highAlphaOut : highAlphaOut - csOut;

        assertLe(highAlphaDiff, standardDiff + 1, "Higher alpha should produce output closer to constant-sum");
    }

    /// @notice Hybrid should never allow full drain (unlike pure constant-sum)
    function test_antiDrain_propertyPreserved() public view {
        uint256 reserveIn = 10_000e18;
        uint256 reserveOut = 10_000e18;

        // Try to drain by swapping a lot
        uint256 amountIn = 9_999e18; // Nearly all of reserveOut

        (uint256 hybridOut,) = curve.getAmountOut(reserveIn, reserveOut, amountIn);

        // Constant-sum would give: min(amountIn, reserveOut) = reserveOut - 1
        uint256 csOut = ConstantSumMath.getAmountOut(amountIn, reserveOut);

        // Hybrid should give LESS than constant-sum for large trades
        // because the constant-product component kicks in
        assertLt(hybridOut, reserveOut, "Hybrid should not allow full drain");
        assertLt(hybridOut, csOut, "Hybrid should give less than constant-sum for large drain attempt");
    }

    /// @notice Small trades at balance: hybrid is nearly 1:1 (like constant-sum)
    function test_smallTradesAtBalance_nearly1to1() public view {
        uint256 reserve = 10_000e18;
        uint256 amountIn = 1e18; // Small trade (0.01% of reserve)

        (uint256 hybridOut,) = curve.getAmountOut(reserve, reserve, amountIn);

        // Should be very close to 1:1
        // With weight ≈ 0.88, and constant-product giving ≈ 0.9999 for small trade:
        // Hybrid ≈ 0.88 * 1.0 + 0.12 * 0.9999 ≈ 0.99999
        uint256 ratio = FullMath.mulDiv(hybridOut, WAD, amountIn);

        // Should be within 5% of 1:1
        assertGt(ratio, 95e16, "Small trade should be > 95% of 1:1");
    }

    /// @notice Fuzz: hybrid output is always between constant-sum and constant-product
    function testFuzz_hybridBoundedByCurves(
        uint256 reserveIn,
        uint256 reserveOut,
        uint256 amountIn
    ) public view {
        reserveIn = bound(reserveIn, 1e15, 1e27);
        reserveOut = bound(reserveOut, 1e15, 1e27);
        amountIn = bound(amountIn, 1e12, reserveIn);

        (uint256 hybridOut,) = curve.getAmountOut(reserveIn, reserveOut, amountIn);
        uint256 cpOut = ConstantProductMath.getAmountOut(reserveIn, reserveOut, amountIn);
        uint256 csOut = ConstantSumMath.getAmountOut(amountIn, reserveOut);

        // Hybrid should always be between constant-product and constant-sum
        assertGe(hybridOut, cpOut, "Hybrid should be >= constant-product output");
        assertLe(hybridOut, csOut, "Hybrid should be <= constant-sum output");
    }

    /// @notice The "blend" property: output = w * cs_out + (1-w) * cp_out
    function test_blendProperty_outputMatchesFormula() public view {
        uint256 reserveIn = 10_000e18;
        uint256 reserveOut = 10_000e18;
        uint256 amountIn = 500e18;

        (uint256 hybridOut,) = curve.getAmountOut(reserveIn, reserveOut, amountIn);

        uint256 weight = curve.getWeight(reserveIn, reserveOut);
        uint256 csOut = ConstantSumMath.getAmountOut(amountIn, reserveOut);
        uint256 cpOut = ConstantProductMath.getAmountOut(reserveIn, reserveOut, amountIn);

        // Expected: w * csOut + (1-w) * cpOut
        uint256 expectedOut = FullMath.mulDiv(weight, csOut, WAD)
            + FullMath.mulDiv(WAD - weight, cpOut, WAD);

        // Should match (within small tolerance for rounding)
        uint256 diff = hybridOut > expectedOut ? hybridOut - expectedOut : expectedOut - hybridOut;
        assertLt(diff, 10, "Hybrid output should match blend formula within rounding");
    }

    /// @notice As pool becomes imbalanced, hybrid moves away from constant-sum
    function test_imbalance_movesAwayFromConstantSum() public view {
        uint256 amountIn = 100e18;

        // Balanced: close to constant-sum
        uint256 reserveBalanced = 10_000e18;
        (uint256 balancedOut,) = curve.getAmountOut(reserveBalanced, reserveBalanced, amountIn);
        uint256 csBalancedOut = ConstantSumMath.getAmountOut(amountIn, reserveBalanced);

        // Imbalanced: further from constant-sum
        uint256 reserveLow = 1_000e18;
        uint256 reserveHigh = 10_000e18;
        (uint256 imbalancedOut,) = curve.getAmountOut(reserveLow, reserveHigh, amountIn);
        uint256 csImbalancedOut = ConstantSumMath.getAmountOut(amountIn, reserveHigh);

        // At balance: hybrid ≈ constant-sum
        uint256 balancedDiff = csBalancedOut > balancedOut ? csBalancedOut - balancedOut : balancedOut - csBalancedOut;

        // At imbalance: hybrid should diverge more from constant-sum
        uint256 imbalancedDiff = csImbalancedOut > imbalancedOut
            ? csImbalancedOut - imbalancedOut
            : imbalancedOut - csImbalancedOut;

        assertGt(imbalancedDiff, balancedDiff, "Imbalanced pool should diverge more from constant-sum");
    }

    /// @notice Verify constant-sum drain guard is active
    function test_constantSum_drainGuard() public view {
        uint256 reserveOut = 1000e18;
        uint256 amountIn = 2000e18; // More than entire reserve

        // Constant-sum caps output at reserveOut - 1
        uint256 csOut = ConstantSumMath.getAmountOut(amountIn, reserveOut);
        assertLe(csOut, reserveOut - 1, "Constant-sum should cap output");

        // Hybrid should also cap
        (uint256 hybridOut,) = curve.getAmountOut(1000e18, reserveOut, amountIn);
        assertLt(hybridOut, reserveOut, "Hybrid should also cap output");
    }

    /// @notice Weight symmetry: weight(a, b) == weight(b, a)
    function test_weightSymmetry() public view {
        uint256 a = 5000e18;
        uint256 b = 8000e18;

        uint256 w1 = curve.getWeight(a, b);
        uint256 w2 = curve.getWeight(b, a);

        assertEq(w1, w2, "Weight should be symmetric");
    }
}
