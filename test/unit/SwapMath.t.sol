// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../../src/curve/SwapMath.sol";

contract SwapMathTest is Test {
    uint256 constant WAD = 1e18;
    uint256 constant FEE_30BPS = 3000; // 0.3%
    uint256 constant ALPHA = 10e18;
    uint256 constant THRESHOLD = 8e17;

    function test_computeSwapStep_basicSwap() public pure {
        SwapMath.SwapStepResult memory result = SwapMath.computeSwapStep(
            1000e18, 1000e18, 100e18, FEE_30BPS, ALPHA, THRESHOLD
        );
        assertGt(result.amountOut, 0, "Should have output");
        assertGt(result.feeAmount, 0, "Should have fee");
        assertEq(result.newReserveIn, 1000e18 + 100e18, "Reserve in should increase by full input");
        assertEq(result.newReserveOut, 1000e18 - result.amountOut, "Reserve out should decrease by output");
    }

    function test_computeSwapStep_feeDeducted() public pure {
        SwapMath.SwapStepResult memory result = SwapMath.computeSwapStep(
            1000e18, 1000e18, 100e18, FEE_30BPS, ALPHA, THRESHOLD
        );
        uint256 expectedFee = (100e18 * FEE_30BPS) / 1_000_000;
        assertEq(result.feeAmount, expectedFee, "Fee should be 0.3% of input");
    }

    function test_computeSwapStep_outputLessThanNoFee() public pure {
        SwapMath.SwapStepResult memory withFee = SwapMath.computeSwapStep(
            1000e18, 1000e18, 100e18, FEE_30BPS, ALPHA, THRESHOLD
        );
        SwapMath.SwapStepResult memory noFee = SwapMath.computeSwapStep(
            1000e18, 1000e18, 100e18, 0, ALPHA, THRESHOLD
        );
        assertLt(withFee.amountOut, noFee.amountOut, "Fee should reduce output");
    }

    function test_computeSwapStep_zeroFee() public pure {
        SwapMath.SwapStepResult memory result = SwapMath.computeSwapStep(
            1000e18, 1000e18, 100e18, 0, ALPHA, THRESHOLD
        );
        assertEq(result.feeAmount, 0, "Zero fee should mean no fee taken");
    }

    function test_computeSwapStep_revertsZeroAmount() public {
        vm.expectRevert(SwapMath.SwapMathZeroAmount.selector);
        SwapMath.computeSwapStep(1000e18, 1000e18, 0, FEE_30BPS, ALPHA, THRESHOLD);
    }

    function test_computeSwapStep_revertsZeroReserve() public {
        vm.expectRevert(SwapMath.SwapMathZeroReserve.selector);
        SwapMath.computeSwapStep(0, 1000e18, 100e18, FEE_30BPS, ALPHA, THRESHOLD);
    }

    function test_computeSwapStep_outputNeverExceedsReserve() public pure {
        SwapMath.SwapStepResult memory result = SwapMath.computeSwapStep(
            100e18, 100e18, 10000e18, FEE_30BPS, ALPHA, THRESHOLD
        );
        assertLt(result.amountOut, 100e18, "Output should never exceed reserve");
    }

    function test_computeSwapStepExactOutput_basic() public pure {
        (uint256 amountIn, uint256 feeAmount) = SwapMath.computeSwapStepExactOutput(
            1000e18, 1000e18, 100e18, FEE_30BPS, ALPHA, THRESHOLD
        );
        assertGt(amountIn, 100e18, "Input should be > output (including fee)");
        assertGt(feeAmount, 0, "Fee should be positive");
    }

    function test_computeSwapStepExactOutput_revertsExceedReserve() public {
        vm.expectRevert(SwapMath.SwapMathInsufficientOutput.selector);
        SwapMath.computeSwapStepExactOutput(1000e18, 1000e18, 1000e18, FEE_30BPS, ALPHA, THRESHOLD);
    }

    function test_getEffectivePrice() public pure {
        uint256 price = SwapMath.getEffectivePrice(100e18, 90e18);
        assertEq(price, 9e17, "90/100 = 0.9");
    }

    function test_computeFee() public pure {
        uint256 fee = SwapMath.computeFee(1000e18, FEE_30BPS);
        assertEq(fee, 3e18, "0.3% of 1000 = 3");
    }

    function test_getMaxOutput() public pure {
        assertEq(SwapMath.getMaxOutput(100e18), 100e18 - 1);
        assertEq(SwapMath.getMaxOutput(0), 0);
    }
}
