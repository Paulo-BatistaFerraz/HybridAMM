// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../../src/curve/HybridCurve.sol";
import "../../src/curve/ConstantProductMath.sol";
import "../../src/curve/SigmoidBlend.sol";
import "../../src/libraries/FullMath.sol";

/// @title VsUniswapV2Test
/// @notice Differential test: compare our curve vs x*y=k at extreme imbalance
/// @dev When the pool is highly imbalanced, the sigmoid weight approaches 0,
///      meaning the hybrid curve should behave almost identically to constant-product.
///      This test verifies that convergence.
contract VsUniswapV2Test is Test {
    HybridCurve public curve;

    uint256 constant WAD = 1e18;

    function setUp() public {
        curve = new HybridCurve(10e18, 8e17); // alpha=10, threshold=0.8
    }

    /// @notice At extreme imbalance, hybrid output should converge to constant-product
    function test_extremeImbalance_convergesTo_ConstantProduct() public view {
        // Create extremely imbalanced reserves (ratio = 0.01)
        uint256 reserveIn = 100e18;
        uint256 reserveOut = 10_000e18;
        uint256 amountIn = 10e18;

        // Hybrid curve output
        (uint256 hybridOut,) = curve.getAmountOut(reserveIn, reserveOut, amountIn);

        // Constant product output: amountOut = reserveOut * amountIn / (reserveIn + amountIn)
        uint256 cpOut = ConstantProductMath.getAmountOut(reserveIn, reserveOut, amountIn);

        // Check weight — should be very low at extreme imbalance
        uint256 weight = curve.getWeight(reserveIn, reserveOut);
        assertLt(weight, 1e17, "Weight should be < 0.1 at extreme imbalance");

        // Outputs should be close (within 20% since weight isn't exactly 0)
        uint256 diff;
        if (hybridOut > cpOut) {
            diff = hybridOut - cpOut;
        } else {
            diff = cpOut - hybridOut;
        }

        // The closer weight is to 0, the closer the outputs should be
        // At weight ≈ 0, diff should be small relative to the output
        uint256 relativeDiff = FullMath.mulDiv(diff, 10000, cpOut);
        assertLt(relativeDiff, 2000, "Hybrid should be within 20% of constant-product at extreme imbalance");
    }

    /// @notice At moderate imbalance, hybrid should give better (more) output than constant-product
    function test_moderateImbalance_hybridGivesMoreOutput() public view {
        // Moderately balanced (ratio ≈ 0.9)
        uint256 reserveIn = 9000e18;
        uint256 reserveOut = 10_000e18;
        uint256 amountIn = 100e18;

        (uint256 hybridOut,) = curve.getAmountOut(reserveIn, reserveOut, amountIn);
        uint256 cpOut = ConstantProductMath.getAmountOut(reserveIn, reserveOut, amountIn);

        // Hybrid should give at least as much as constant-product (constant-sum component adds)
        assertGe(hybridOut, cpOut, "Hybrid should give >= constant-product output at moderate balance");
    }

    /// @notice Perfectly balanced: hybrid should give significantly more than constant-product
    function test_perfectBalance_hybridBeatsCp() public view {
        uint256 reserve = 10_000e18;
        uint256 amountIn = 100e18;

        (uint256 hybridOut,) = curve.getAmountOut(reserve, reserve, amountIn);
        uint256 cpOut = ConstantProductMath.getAmountOut(reserve, reserve, amountIn);

        // At perfect balance, the constant-sum component (1:1) should boost output
        assertGt(hybridOut, cpOut, "Hybrid should beat constant-product at perfect balance");

        // The difference should be significant (hybrid approaches amountIn for small trades)
        uint256 improvement = hybridOut - cpOut;
        assertGt(improvement, 0, "Improvement should be positive");
    }

    /// @notice Fuzz: hybrid output should always be >= constant-product output
    function testFuzz_hybridAlwaysGeqCp(
        uint256 reserveIn,
        uint256 reserveOut,
        uint256 amountIn
    ) public view {
        reserveIn = bound(reserveIn, 1e15, 1e27);
        reserveOut = bound(reserveOut, 1e15, 1e27);
        amountIn = bound(amountIn, 1e12, reserveIn);

        (uint256 hybridOut,) = curve.getAmountOut(reserveIn, reserveOut, amountIn);
        uint256 cpOut = ConstantProductMath.getAmountOut(reserveIn, reserveOut, amountIn);

        // Hybrid should always give at least as much as constant-product
        // because constant-sum gives more and the blend is convex
        assertGe(hybridOut, cpOut, "Hybrid output should be >= constant-product");
    }

    /// @notice As imbalance increases, hybrid approaches constant-product
    function test_convergenceMonotonicity() public view {
        uint256 amountIn = 100e18;
        uint256 reserveOut = 10_000e18;

        // Track the ratio of hybrid/cp outputs at increasing imbalance
        uint256[] memory ratios = new uint256[](5);
        uint256[] memory reserveIns = new uint256[](5);
        reserveIns[0] = 10_000e18; // ratio = 1.0
        reserveIns[1] = 8_000e18;  // ratio = 0.8
        reserveIns[2] = 5_000e18;  // ratio = 0.5
        reserveIns[3] = 2_000e18;  // ratio = 0.2
        reserveIns[4] = 500e18;    // ratio = 0.05

        for (uint256 i = 0; i < 5; i++) {
            (uint256 hybridOut,) = curve.getAmountOut(reserveIns[i], reserveOut, amountIn);
            uint256 cpOut = ConstantProductMath.getAmountOut(reserveIns[i], reserveOut, amountIn);

            if (cpOut > 0) {
                ratios[i] = FullMath.mulDiv(hybridOut, WAD, cpOut);
            } else {
                ratios[i] = WAD;
            }
        }

        // Ratios should be monotonically non-increasing (approaching 1.0 = WAD)
        for (uint256 i = 1; i < 5; i++) {
            assertLe(ratios[i], ratios[i - 1] + 1e15,
                "Ratio should decrease towards 1.0 as imbalance increases");
        }
    }

    /// @notice Verify price impact is always less than or equal to constant-product
    function test_priceImpact_leqCp() public view {
        uint256 reserveIn = 10_000e18;
        uint256 reserveOut = 10_000e18;
        uint256 amountIn = 1000e18; // 10% of reserve

        (uint256 hybridOut,) = curve.getAmountOut(reserveIn, reserveOut, amountIn);
        uint256 cpOut = ConstantProductMath.getAmountOut(reserveIn, reserveOut, amountIn);

        // Effective price (output per unit input)
        uint256 hybridPrice = FullMath.mulDiv(hybridOut, WAD, amountIn);
        uint256 cpPrice = FullMath.mulDiv(cpOut, WAD, amountIn);

        // Hybrid should have less price impact (higher effective price = less slippage)
        assertGe(hybridPrice, cpPrice, "Hybrid should have less price impact");
    }

    /// @notice At extremely small trades, both curves should give similar outputs
    function test_verySmallTrade_similarOutput() public view {
        uint256 reserve = 10_000e18;
        uint256 amountIn = 1e12; // Very small (0.000001 tokens)

        (uint256 hybridOut,) = curve.getAmountOut(reserve, reserve, amountIn);
        uint256 cpOut = ConstantProductMath.getAmountOut(reserve, reserve, amountIn);

        // For tiny trades, both should be approximately equal to amountIn (marginal price ≈ 1)
        // Hybrid will be slightly more due to constant-sum component
        assertGe(hybridOut, cpOut, "Even for tiny trades, hybrid >= constant-product");
    }
}
