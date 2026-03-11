// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../../src/periphery/SwapRouter.sol";
import "../../src/periphery/PoolFactory.sol";

contract SwapRouterTest is Test {
    SwapRouter public router;
    PoolFactory public factory;

    function setUp() public {
        factory = new PoolFactory();
        router = new SwapRouter(address(factory));
    }

    function test_constructor_setsFactory() public view {
        assertEq(router.factory(), address(factory));
    }

    function test_exactInputSingle_revertsExpired() public {
        vm.warp(1000);
        vm.expectRevert(SwapRouter.SwapRouterExpired.selector);
        router.exactInputSingle(ISwapRouter.ExactInputSingleParams({
            tokenIn: address(1),
            tokenOut: address(2),
            fee: 3000,
            recipient: address(this),
            deadline: 999,
            amountIn: 1e18,
            amountOutMinimum: 0,
            sqrtPriceLimitX96: 0
        }));
    }

    function test_exactOutputSingle_revertsExpired() public {
        vm.warp(1000);
        vm.expectRevert(SwapRouter.SwapRouterExpired.selector);
        router.exactOutputSingle(ISwapRouter.ExactOutputSingleParams({
            tokenIn: address(1),
            tokenOut: address(2),
            fee: 3000,
            recipient: address(this),
            deadline: 999,
            amountOut: 1e18,
            amountInMaximum: type(uint256).max,
            sqrtPriceLimitX96: 0
        }));
    }
}
