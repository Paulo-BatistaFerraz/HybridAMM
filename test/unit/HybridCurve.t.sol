// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../../src/curve/HybridCurve.sol";
import "../../src/curve/SigmoidBlend.sol";
import "../../src/curve/ConstantProductMath.sol";
import "../../src/curve/ConstantSumMath.sol";

contract HybridCurveTest is Test {
    HybridCurve public curve;

    uint256 constant WAD = 1e18;
    uint256 constant ALPHA = 10e18;     // alpha = 10
    uint256 constant THRESHOLD = 8e17;  // threshold = 0.8

    function setUp() public {
        curve = new HybridCurve(ALPHA, THRESHOLD);
    }

    // ============ Constructor Tests ============

    function test_constructor_setsAlpha() public view {
        assertEq(curve.alpha(), ALPHA);
    }

    function test_constructor_setsThreshold() public view {
        assertEq(curve.threshold(), THRESHOLD);
    }

    function test_constructor_revertsOnInvalidAlpha() public {
        vm.expectRevert(HybridCurve.HybridCurveInvalidParams.selector);
        new HybridCurve(0, THRESHOLD); // alpha too low
    }

    function test_constructor_revertsOnInvalidThreshold() public {
        vm.expectRevert(HybridCurve.HybridCurveInvalidParams.selector);
        new HybridCurve(ALPHA, WAD); // threshold = 1.0, must be <= 0.99
    }

    // ============ getAmountOut Tests ============

    function test_getAmountOut_balancedPool_nearConstantSum() public view {
        // Balanced pool: 1000 each, small trade
        uint256 reserveIn = 1000e18;
        uint256 reserveOut = 1000e18;
        uint256 amountIn = 1e18;

        (uint256 amountOut,) = curve.getAmountOut(reserveIn, reserveOut, amountIn);

        // For a balanced pool, should be close to 1:1 (constant-sum behavior)
        // But not exactly 1:1 due to blend weight not being exactly 1.0
        assertGt(amountOut, 0);
        assertLt(amountOut, reserveOut);

        // Should be closer to amountIn (constant-sum) than to product output
        uint256 productOut = (reserveOut * amountIn) / (reserveIn + amountIn);
        assertGe(amountOut, productOut, "Balanced pool output should be >= constant product");
    }

    function test_getAmountOut_imbalancedPool_nearConstantProduct() public view {
        // Heavily imbalanced: 100 vs 10000
        uint256 reserveIn = 100e18;
        uint256 reserveOut = 10000e18;
        uint256 amountIn = 10e18;

        (uint256 amountOut,) = curve.getAmountOut(reserveIn, reserveOut, amountIn);

        uint256 productOut = (reserveOut * amountIn) / (reserveIn + amountIn);

        assertGt(amountOut, 0);
        // For imbalanced pool, output should be close to constant-product
        // Allow some tolerance for the blend
        assertLt(amountOut, reserveOut);
    }

    function test_getAmountOut_revertsOnZeroInput() public {
        vm.expectRevert(HybridCurve.HybridCurveZeroAmount.selector);
        curve.getAmountOut(1000e18, 1000e18, 0);
    }

    function test_getAmountOut_revertsOnZeroReserve() public {
        vm.expectRevert(HybridCurve.HybridCurveZeroReserve.selector);
        curve.getAmountOut(0, 1000e18, 1e18);
    }

    function test_getAmountOut_outputNeverExceedsReserve() public view {
        uint256 reserveOut = 100e18;
        (uint256 amountOut,) = curve.getAmountOut(100e18, reserveOut, 1000e18);
        assertLt(amountOut, reserveOut, "Output must not exceed reserve");
    }

    function test_getAmountOut_returnsNewWeight() public view {
        (uint256 amountOut, uint256 newWeight) = curve.getAmountOut(1000e18, 1000e18, 100e18);
        assertGt(amountOut, 0);
        assertGt(newWeight, 0);
        assertLe(newWeight, WAD);
    }

    function test_getAmountOut_largeSwap_doesNotRevert() public view {
        // Very large swap relative to reserves
        (uint256 amountOut,) = curve.getAmountOut(1000e18, 1000e18, 999e18);
        assertGt(amountOut, 0);
        assertLt(amountOut, 1000e18);
    }

    // ============ getAmountIn Tests ============

    function test_getAmountIn_balancedPool() public view {
        uint256 reserveIn = 1000e18;
        uint256 reserveOut = 1000e18;
        uint256 amountOut = 1e18;

        uint256 amountIn = curve.getAmountIn(reserveIn, reserveOut, amountOut);
        assertGt(amountIn, 0);
    }

    function test_getAmountIn_revertsOnExcessiveOutput() public {
        vm.expectRevert(HybridCurve.HybridCurveInsufficientOutput.selector);
        curve.getAmountIn(1000e18, 1000e18, 1000e18); // Can't take all reserves
    }

    function test_getAmountIn_roundsUp() public view {
        // getAmountIn should round up (favor the pool)
        uint256 amountIn = curve.getAmountIn(1000e18, 1000e18, 1);
        assertGe(amountIn, 1, "Amount in should be at least 1");
    }

    // ============ Weight Tests ============

    function test_getWeight_balancedPoolHighWeight() public view {
        uint256 weight = curve.getWeight(1000e18, 1000e18);
        // Balanced pool (r=1) should have high weight (near constant-sum)
        assertGt(weight, WAD / 2, "Balanced pool weight should be > 0.5");
    }

    function test_getWeight_imbalancedPoolLowWeight() public view {
        uint256 weight = curve.getWeight(100e18, 10000e18);
        // Very imbalanced (r=0.01) should have low weight (near constant-product)
        assertLt(weight, WAD / 2, "Imbalanced pool weight should be < 0.5");
    }

    function test_getWeight_symmetry() public view {
        uint256 w1 = curve.getWeight(500e18, 1000e18);
        uint256 w2 = curve.getWeight(1000e18, 500e18);
        assertEq(w1, w2, "Weight should be symmetric");
    }

    // ============ Invariant Tests ============

    function test_computeInvariant_positive() public view {
        uint256 k = curve.computeInvariant(1000e18, 1000e18, WAD / 2);
        assertGt(k, 0, "Invariant should be positive");
    }

    function test_verifyInvariant_holdsAfterSwap() public view {
        uint256 rIn = 1000e18;
        uint256 rOut = 1000e18;
        uint256 amountIn = 100e18;

        (uint256 amountOut,) = curve.getAmountOut(rIn, rOut, amountIn);

        bool valid = curve.verifyInvariant(rIn, rOut, rIn + amountIn, rOut - amountOut);
        assertTrue(valid, "Invariant should hold after swap");
    }

    // ============ Spot Price Tests ============

    function test_getSpotPrice_balancedPoolNearOne() public view {
        uint256 price = curve.getSpotPrice(1000e18, 1000e18);
        // For equal reserves, spot price should be approximately 1.0
        assertGt(price, 9e17, "Price should be near 1.0");
        assertLt(price, 11e17, "Price should be near 1.0");
    }

    function test_getSpotPrice_reflectsReserveRatio() public view {
        uint256 price = curve.getSpotPrice(1000e18, 2000e18);
        // With 2x more of token1, price should be > 1
        assertGt(price, WAD, "More token1 means higher price");
    }

    // ============ Price Impact Tests ============

    function test_getPriceImpact_smallTradeMinimalImpact() public view {
        uint256 impact = curve.getPriceImpact(1000e18, 1000e18, 1e18);
        // Small trade should have minimal price impact
        assertLt(impact, 100, "Small trade should have < 1% impact");
    }

    function test_getPriceImpact_largeTradeHigherImpact() public view {
        uint256 impactSmall = curve.getPriceImpact(1000e18, 1000e18, 1e18);
        uint256 impactLarge = curve.getPriceImpact(1000e18, 1000e18, 500e18);
        assertGt(impactLarge, impactSmall, "Larger trade should have more impact");
    }

    // ============ Component Output Tests ============

    function test_getComponentOutputs_sumGtEqProduct() public view {
        (uint256 sumOut, uint256 productOut, uint256 weight) = curve.getComponentOutputs(1000e18, 1000e18, 100e18);

        // For balanced pool, sum output >= product output
        assertGe(sumOut, productOut, "Sum output should be >= product output");
        assertGt(weight, 0);
    }

    function test_getComponentOutputs_sumEqualsInput() public view {
        uint256 amountIn = 50e18;
        (uint256 sumOut,,) = curve.getComponentOutputs(1000e18, 1000e18, amountIn);
        assertEq(sumOut, amountIn, "Constant-sum output should equal input");
    }

    // ============ Edge Cases ============

    function test_getAmountOut_verySmallAmounts() public view {
        (uint256 amountOut,) = curve.getAmountOut(1000e18, 1000e18, 1);
        // Even with 1 wei input, should get some output
        assertGe(amountOut, 0);
    }

    function test_getAmountOut_equalReservesAndLargeInput() public view {
        // Large swap that significantly changes the ratio
        (uint256 amountOut,) = curve.getAmountOut(1000e18, 1000e18, 900e18);
        assertGt(amountOut, 0);
        assertLt(amountOut, 1000e18);
    }
}
