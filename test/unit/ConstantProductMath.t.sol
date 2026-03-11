// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../../src/curve/ConstantProductMath.sol";

contract ConstantProductMathTest is Test {
    uint256 constant WAD = 1e18;

    function test_getAmountOut_knownValues() public pure {
        // 1000 in, 1000 out, swap 100 → expect 1000*100/(1000+100) ≈ 90.909
        uint256 out = ConstantProductMath.getAmountOut(1000e18, 1000e18, 100e18);
        uint256 expected = (1000e18 * 100e18) / (1000e18 + 100e18);
        assertEq(out, expected);
    }

    function test_getAmountOut_revertsZeroAmount() public {
        vm.expectRevert(ConstantProductMath.ConstantProductZeroAmount.selector);
        ConstantProductMath.getAmountOut(1000e18, 1000e18, 0);
    }

    function test_getAmountOut_revertsZeroReserve() public {
        vm.expectRevert(ConstantProductMath.ConstantProductZeroReserve.selector);
        ConstantProductMath.getAmountOut(0, 1000e18, 100e18);
    }

    function test_getAmountIn_knownValues() public pure {
        uint256 amountIn = ConstantProductMath.getAmountIn(1000e18, 1000e18, 90909090909090909090);
        assertGt(amountIn, 0);
    }

    function test_getAmountIn_revertsOnExceedReserve() public {
        vm.expectRevert(ConstantProductMath.ConstantProductInsufficientReserve.selector);
        ConstantProductMath.getAmountIn(1000e18, 1000e18, 1000e18);
    }

    function test_computeK() public pure {
        uint256 k = ConstantProductMath.computeK(1000e18, 1000e18);
        assertEq(k, (1000e18 * 1000e18) / WAD);
    }

    function test_getSpotPrice_equalReserves() public pure {
        uint256 price = ConstantProductMath.getSpotPrice(1000e18, 1000e18);
        assertEq(price, WAD);
    }

    function test_getSpotPrice_unequalReserves() public pure {
        uint256 price = ConstantProductMath.getSpotPrice(1000e18, 2000e18);
        assertEq(price, 2e18);
    }

    function test_getPriceImpact_smallTrade() public pure {
        uint256 impact = ConstantProductMath.getPriceImpact(1000e18, 1000e18, 1e18);
        assertLt(impact, 100); // < 1%
    }

    function test_getPriceImpact_largeTrade() public pure {
        uint256 impact = ConstantProductMath.getPriceImpact(1000e18, 1000e18, 500e18);
        assertGt(impact, 0);
    }

    function test_verifyInvariant_holdsWithFee() public pure {
        // Simulate swap with fee: reserve increases on input side
        bool valid = ConstantProductMath.verifyInvariant(1000e18, 1000e18, 1100e18, 910e18);
        // k_before = 1000 * 1000 = 1M, k_after = 1100 * 910 = 1.001M
        assertTrue(valid);
    }

    function test_quote_proportional() public pure {
        uint256 amountB = ConstantProductMath.quote(100e18, 1000e18, 2000e18);
        assertEq(amountB, 200e18);
    }
}
