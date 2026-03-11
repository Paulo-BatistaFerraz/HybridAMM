// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../../src/curve/ConstantSumMath.sol";

contract ConstantSumMathTest is Test {
    uint256 constant WAD = 1e18;

    function test_getAmountOut_oneToOne() public pure {
        uint256 out = ConstantSumMath.getAmountOut(1000e18, 100e18);
        assertEq(out, 100e18, "Should be 1:1");
    }

    function test_getAmountOut_cappedAtReserve() public pure {
        uint256 out = ConstantSumMath.getAmountOut(100e18, 200e18);
        assertEq(out, 100e18, "Should cap at reserve");
    }

    function test_getAmountOut_revertsZero() public {
        vm.expectRevert(ConstantSumMath.ConstantSumZeroAmount.selector);
        ConstantSumMath.getAmountOut(1000e18, 0);
    }

    function test_getAmountIn_oneToOne() public pure {
        uint256 amountIn = ConstantSumMath.getAmountIn(1000e18, 100e18);
        assertEq(amountIn, 100e18);
    }

    function test_getAmountIn_revertsExceedReserve() public {
        vm.expectRevert(ConstantSumMath.ConstantSumInsufficientReserve.selector);
        ConstantSumMath.getAmountIn(100e18, 200e18);
    }

    function test_computeK() public pure {
        uint256 k = ConstantSumMath.computeK(500e18, 500e18);
        assertEq(k, 1000e18);
    }

    function test_getSpotPrice_alwaysOne() public pure {
        uint256 price = ConstantSumMath.getSpotPrice();
        assertEq(price, WAD);
    }

    function test_getPriceImpact_zeroBelowReserve() public pure {
        uint256 impact = ConstantSumMath.getPriceImpact(1000e18, 500e18);
        assertEq(impact, 0);
    }

    function test_getPriceImpact_positiveAboveReserve() public pure {
        uint256 impact = ConstantSumMath.getPriceImpact(100e18, 200e18);
        assertGt(impact, 0);
    }

    function test_verifyInvariant() public pure {
        assertTrue(ConstantSumMath.verifyInvariant(500e18, 500e18, 600e18, 400e18));
    }

    function test_wouldDrain() public pure {
        assertTrue(ConstantSumMath.wouldDrain(100e18, 100e18));
        assertTrue(ConstantSumMath.wouldDrain(100e18, 200e18));
        assertFalse(ConstantSumMath.wouldDrain(100e18, 50e18));
    }
}
