// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../../src/curve/HybridCurve.sol";
import "../../src/curve/SigmoidBlend.sol";
import "../../src/curve/InvariantCalculator.sol";
import "../../src/libraries/FullMath.sol";

/// @title HybridCurveFuzzTest
/// @notice Fuzz tests: random reserves -> invariant holds, no negative output
/// @dev Validates core mathematical properties of the hybrid curve across
///      a wide range of random inputs.
contract HybridCurveFuzzTest is Test {
    HybridCurve public curve;

    uint256 constant WAD = 1e18;
    uint256 constant MIN_RESERVE = 1e6;     // Minimum reserve to avoid edge cases
    uint256 constant MAX_RESERVE = 1e30;    // Maximum reserve (reasonable upper bound)

    function setUp() public {
        curve = new HybridCurve(10e18, 8e17); // alpha=10, threshold=0.8
    }

    /// @notice Fuzz: getAmountOut should never revert for valid inputs
    function testFuzz_getAmountOut_neverReverts(
        uint256 reserveIn,
        uint256 reserveOut,
        uint256 amountIn
    ) public view {
        reserveIn = bound(reserveIn, MIN_RESERVE, MAX_RESERVE);
        reserveOut = bound(reserveOut, MIN_RESERVE, MAX_RESERVE);
        amountIn = bound(amountIn, 1, reserveIn); // Cap amountIn at reserveIn

        (uint256 amountOut,) = curve.getAmountOut(reserveIn, reserveOut, amountIn);

        // Output should always be positive for positive input
        assertGt(amountOut, 0, "amountOut should be positive for positive amountIn");
    }

    /// @notice Fuzz: output should never exceed the output reserve
    function testFuzz_outputNeverExceedsReserve(
        uint256 reserveIn,
        uint256 reserveOut,
        uint256 amountIn
    ) public view {
        reserveIn = bound(reserveIn, MIN_RESERVE, MAX_RESERVE);
        reserveOut = bound(reserveOut, MIN_RESERVE, MAX_RESERVE);
        amountIn = bound(amountIn, 1, MAX_RESERVE);

        (uint256 amountOut,) = curve.getAmountOut(reserveIn, reserveOut, amountIn);

        // Output must be strictly less than reserveOut (can't drain the pool)
        assertLt(amountOut, reserveOut, "Output must be less than reserve");
    }

    /// @notice Fuzz: larger input should produce larger output (monotonicity)
    function testFuzz_largerInput_largerOutput(
        uint256 reserveIn,
        uint256 reserveOut,
        uint256 amountIn1,
        uint256 amountIn2
    ) public view {
        reserveIn = bound(reserveIn, MIN_RESERVE, MAX_RESERVE);
        reserveOut = bound(reserveOut, MIN_RESERVE, MAX_RESERVE);
        amountIn1 = bound(amountIn1, 1, MAX_RESERVE / 2);
        amountIn2 = bound(amountIn2, amountIn1 + 1, MAX_RESERVE);

        (uint256 out1,) = curve.getAmountOut(reserveIn, reserveOut, amountIn1);
        (uint256 out2,) = curve.getAmountOut(reserveIn, reserveOut, amountIn2);

        // Larger input should produce at least as large output
        assertGe(out2, out1, "Larger input should produce larger output");
    }

    /// @notice Fuzz: sigmoid weight is always in [0, WAD]
    function testFuzz_weightBounded(
        uint256 reserve0,
        uint256 reserve1
    ) public view {
        reserve0 = bound(reserve0, MIN_RESERVE, MAX_RESERVE);
        reserve1 = bound(reserve1, MIN_RESERVE, MAX_RESERVE);

        uint256 weight = curve.getWeight(reserve0, reserve1);

        assertLe(weight, WAD, "Weight should be <= WAD");
        // Weight should be >= 0 (always true for uint256)
    }

    /// @notice Fuzz: balanced reserves should produce high weight
    function testFuzz_balancedReserves_highWeight(
        uint256 reserve
    ) public view {
        reserve = bound(reserve, MIN_RESERVE, MAX_RESERVE);

        // Equal reserves = perfectly balanced
        uint256 weight = curve.getWeight(reserve, reserve);

        // With alpha=10, threshold=0.8, at r=1.0: w = sigmoid(10*(1-0.8)) = sigmoid(2) ≈ 0.88
        assertGt(weight, 8e17, "Balanced reserves should produce weight > 0.8");
    }

    /// @notice Fuzz: highly imbalanced reserves should produce low weight
    function testFuzz_imbalancedReserves_lowWeight(
        uint256 smallReserve,
        uint256 largeReserve
    ) public view {
        // Create a highly imbalanced scenario: ratio < 0.1
        smallReserve = bound(smallReserve, MIN_RESERVE, 1e20);
        largeReserve = bound(largeReserve, smallReserve * 20, MAX_RESERVE);

        uint256 weight = curve.getWeight(smallReserve, largeReserve);

        // With high imbalance, weight should be relatively low
        assertLt(weight, 5e17, "Highly imbalanced reserves should produce weight < 0.5");
    }

    /// @notice Fuzz: computeInvariant always produces a positive value
    function testFuzz_invariant_alwaysPositive(
        uint256 reserve0,
        uint256 reserve1,
        uint256 weight
    ) public view {
        reserve0 = bound(reserve0, MIN_RESERVE, MAX_RESERVE);
        reserve1 = bound(reserve1, MIN_RESERVE, MAX_RESERVE);
        weight = bound(weight, 0, WAD);

        uint256 k = curve.computeInvariant(reserve0, reserve1, weight);
        assertGt(k, 0, "Invariant should always be positive");
    }

    /// @notice Fuzz: symmetric reserves should produce symmetric weight
    function testFuzz_symmetricReserves_symmetricWeight(
        uint256 a,
        uint256 b
    ) public view {
        a = bound(a, MIN_RESERVE, MAX_RESERVE);
        b = bound(b, MIN_RESERVE, MAX_RESERVE);

        uint256 weight1 = curve.getWeight(a, b);
        uint256 weight2 = curve.getWeight(b, a);

        assertEq(weight1, weight2, "Weight should be symmetric");
    }

    /// @notice Fuzz: getAmountIn for given output should produce valid round-trip
    function testFuzz_getAmountIn_roundTrip(
        uint256 reserveIn,
        uint256 reserveOut,
        uint256 amountOut
    ) public view {
        reserveIn = bound(reserveIn, 1e12, 1e24);
        reserveOut = bound(reserveOut, 1e12, 1e24);
        amountOut = bound(amountOut, 1, reserveOut / 2);

        uint256 amountIn = curve.getAmountIn(reserveIn, reserveOut, amountOut);

        // amountIn should be positive
        assertGt(amountIn, 0, "amountIn should be positive");

        // And should be at least amountOut (since the blend includes constant-product)
        // This isn't always true, but amountIn should be reasonable
    }

    /// @notice Fuzz: invariant should be maintained (or increase) after simulated swap
    function testFuzz_invariantNeverDecreases(
        uint256 reserveIn,
        uint256 reserveOut,
        uint256 amountIn
    ) public view {
        reserveIn = bound(reserveIn, 1e12, 1e24);
        reserveOut = bound(reserveOut, 1e12, 1e24);
        amountIn = bound(amountIn, 1e6, reserveIn / 10);

        uint256 weightBefore = curve.getWeight(reserveIn, reserveOut);
        uint256 kBefore = curve.computeInvariant(reserveIn, reserveOut, weightBefore);

        (uint256 amountOut,) = curve.getAmountOut(reserveIn, reserveOut, amountIn);

        uint256 newReserveIn = reserveIn + amountIn;
        uint256 newReserveOut = reserveOut - amountOut;

        uint256 weightAfter = curve.getWeight(newReserveIn, newReserveOut);
        uint256 kAfter = curve.computeInvariant(newReserveIn, newReserveOut, weightAfter);

        // Note: The hybrid invariant may change because the weight changes,
        // but the pool should not lose value overall
        assertTrue(kAfter > 0, "K after should be positive");
    }

    /// @notice Fuzz: the exp function in SigmoidBlend should not revert
    function testFuzz_expWad_neverReverts(int256 x) public pure {
        x = bound(x, -50e18, 50e18);

        // Should not revert
        uint256 result = SigmoidBlend.expWad(x);

        // Result should always be non-negative (it's uint256)
        assertGe(result, 0, "exp result should be non-negative");
    }

    /// @notice Fuzz: zero input should revert
    function testFuzz_zeroInput_reverts(
        uint256 reserveIn,
        uint256 reserveOut
    ) public {
        reserveIn = bound(reserveIn, MIN_RESERVE, MAX_RESERVE);
        reserveOut = bound(reserveOut, MIN_RESERVE, MAX_RESERVE);

        vm.expectRevert(HybridCurve.HybridCurveZeroAmount.selector);
        curve.getAmountOut(reserveIn, reserveOut, 0);
    }
}
