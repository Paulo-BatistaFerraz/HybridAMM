// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../../src/liquidity/ConcentratedLiquidity.sol";
import "../../src/curve/TickMath.sol";

contract ConcentratedLiquidityTest is Test {
    function test_getAmountsForLiquidity_belowRange() public pure {
        uint160 sqrtPrice = TickMath.getSqrtRatioAtTick(-1000);
        (uint256 a0, uint256 a1) = ConcentratedLiquidity.getAmountsForLiquidity(sqrtPrice, 0, 100, 1e12);
        assertGt(a0, 0, "Below range: only token0");
        assertEq(a1, 0, "Below range: no token1");
    }

    function test_getAmountsForLiquidity_aboveRange() public pure {
        uint160 sqrtPrice = TickMath.getSqrtRatioAtTick(1000);
        (uint256 a0, uint256 a1) = ConcentratedLiquidity.getAmountsForLiquidity(sqrtPrice, -100, 0, 1e12);
        assertEq(a0, 0, "Above range: no token0");
        assertGt(a1, 0, "Above range: only token1");
    }

    function test_getAmountsForLiquidity_withinRange() public pure {
        uint160 sqrtPrice = TickMath.getSqrtRatioAtTick(0);
        (uint256 a0, uint256 a1) = ConcentratedLiquidity.getAmountsForLiquidity(sqrtPrice, -100, 100, 1e12);
        assertGt(a0, 0, "Within range: token0 needed");
        assertGt(a1, 0, "Within range: token1 needed");
    }

    function test_getAmountsForLiquidity_revertsInvalidRange() public {
        vm.expectRevert(ConcentratedLiquidity.ConcentratedLiquidityInvalidRange.selector);
        ConcentratedLiquidity.getAmountsForLiquidity(TickMath.getSqrtRatioAtTick(0), 100, -100, 1e12);
    }
}
