// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../../src/curve/SigmoidBlend.sol";

contract SigmoidBlendTest is Test {
    uint256 constant WAD = 1e18;
    uint256 constant ALPHA = 10e18;
    uint256 constant THRESHOLD = 8e17;

    function test_calculateWeight_balancedHighWeight() public pure {
        uint256 weight = SigmoidBlend.calculateWeight(1000e18, 1000e18, ALPHA, THRESHOLD);
        assertGt(weight, WAD * 8 / 10, "Balanced pool weight should be > 0.8");
    }

    function test_calculateWeight_imbalancedLowWeight() public pure {
        uint256 weight = SigmoidBlend.calculateWeight(100e18, 10000e18, ALPHA, THRESHOLD);
        assertLt(weight, WAD / 2, "Very imbalanced pool weight should be < 0.5");
    }

    function test_calculateWeight_atThresholdNearHalf() public pure {
        // ratio = 0.8 (threshold), weight should be ~0.5
        uint256 weight = SigmoidBlend.calculateWeight(800e18, 1000e18, ALPHA, THRESHOLD);
        assertGt(weight, WAD * 4 / 10, "At threshold, weight near 0.5");
        assertLt(weight, WAD * 6 / 10, "At threshold, weight near 0.5");
    }

    function test_calculateWeight_symmetric() public pure {
        uint256 w1 = SigmoidBlend.calculateWeight(500e18, 1000e18, ALPHA, THRESHOLD);
        uint256 w2 = SigmoidBlend.calculateWeight(1000e18, 500e18, ALPHA, THRESHOLD);
        assertEq(w1, w2, "Weight should be symmetric in reserves");
    }

    function test_calculateWeight_monotonic() public pure {
        // More balanced = higher weight
        uint256 w1 = SigmoidBlend.calculateWeight(100e18, 1000e18, ALPHA, THRESHOLD); // ratio = 0.1
        uint256 w2 = SigmoidBlend.calculateWeight(500e18, 1000e18, ALPHA, THRESHOLD); // ratio = 0.5
        uint256 w3 = SigmoidBlend.calculateWeight(900e18, 1000e18, ALPHA, THRESHOLD); // ratio = 0.9

        assertLt(w1, w2, "More balanced should have higher weight");
        assertLt(w2, w3, "More balanced should have higher weight");
    }

    function test_calculateWeight_revertsZeroReserve() public {
        vm.expectRevert(SigmoidBlend.SigmoidZeroReserve.selector);
        SigmoidBlend.calculateWeight(0, 1000e18, ALPHA, THRESHOLD);
    }

    function test_calculateWeight_highAlphaSharperTransition() public pure {
        uint256 lowAlpha = 2e18;
        uint256 highAlpha = 40e18;

        // At ratio = 0.5 (below threshold of 0.8)
        uint256 wLow = SigmoidBlend.calculateWeight(500e18, 1000e18, lowAlpha, THRESHOLD);
        uint256 wHigh = SigmoidBlend.calculateWeight(500e18, 1000e18, highAlpha, THRESHOLD);

        // High alpha should push weight closer to 0 when below threshold
        assertLt(wHigh, wLow, "Higher alpha = steeper = lower weight below threshold");
    }

    function test_computeImbalanceRatio_perfect() public pure {
        uint256 ratio = SigmoidBlend.computeImbalanceRatio(1000e18, 1000e18);
        assertEq(ratio, WAD, "Equal reserves = ratio of 1.0");
    }

    function test_computeImbalanceRatio_half() public pure {
        uint256 ratio = SigmoidBlend.computeImbalanceRatio(500e18, 1000e18);
        assertEq(ratio, WAD / 2, "Half reserves = ratio of 0.5");
    }

    function test_expWad_zero() public pure {
        uint256 result = SigmoidBlend.expWad(0);
        assertEq(result, WAD, "exp(0) = 1");
    }

    function test_expWad_positive() public pure {
        uint256 result = SigmoidBlend.expWad(int256(WAD)); // e^1
        // e ≈ 2.718, so result ≈ 2.718e18
        assertGt(result, 27e17);
        assertLt(result, 28e17);
    }

    function test_expWad_negative() public pure {
        uint256 result = SigmoidBlend.expWad(-int256(WAD)); // e^-1
        // 1/e ≈ 0.368
        assertGt(result, 36e16);
        assertLt(result, 38e16);
    }

    function test_expWad_largeNegativeReturnsZero() public pure {
        uint256 result = SigmoidBlend.expWad(-50e18);
        assertEq(result, 0);
    }

    function test_validateParams_valid() public pure {
        assertTrue(SigmoidBlend.validateParams(10e18, 8e17));
        assertTrue(SigmoidBlend.validateParams(1e18, 5e17));
        assertTrue(SigmoidBlend.validateParams(50e18, 99e16));
    }

    function test_validateParams_invalid() public pure {
        assertFalse(SigmoidBlend.validateParams(0, 8e17));      // alpha too low
        assertFalse(SigmoidBlend.validateParams(51e18, 8e17));   // alpha too high
        assertFalse(SigmoidBlend.validateParams(10e18, 4e17));   // threshold too low
        assertFalse(SigmoidBlend.validateParams(10e18, WAD));    // threshold too high
    }

    function test_sigmoidDerivative_maxAtHalf() public pure {
        // Sigmoid derivative is maximum when w = 0.5
        uint256 derivAtHalf = SigmoidBlend.sigmoidDerivative(WAD / 2, ALPHA);
        uint256 derivAtQuarter = SigmoidBlend.sigmoidDerivative(WAD / 4, ALPHA);
        assertGt(derivAtHalf, derivAtQuarter);
    }
}
