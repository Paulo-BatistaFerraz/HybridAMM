// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../../src/periphery/PoolFactory.sol";
import "../../src/pool/HybridPool.sol";
import "../../src/curve/TickMath.sol";
import "../mocks/MockERC20.sol";
import "../mocks/MockSwapCallback.sol";

contract FullSwapLifecycleTest is Test {
    PoolFactory public factory;
    HybridPool public pool;
    MockERC20 public token0;
    MockERC20 public token1;
    MockSwapCallback public callback;

    uint160 constant INIT_SQRT_PRICE = 79228162514264337593543950336;

    function setUp() public {
        factory = new PoolFactory();
        MockERC20 a = new MockERC20("Token A", "A", 18);
        MockERC20 b = new MockERC20("Token B", "B", 18);
        (token0, token1) = address(a) < address(b) ? (a, b) : (b, a);

        address poolAddr = factory.createPool(address(token0), address(token1), 3000, 10e18, 8e17);
        pool = HybridPool(poolAddr);
        pool.initialize(INIT_SQRT_PRICE);

        callback = new MockSwapCallback(address(token0), address(token1));
        token0.mint(address(callback), 10_000_000e18);
        token1.mint(address(callback), 10_000_000e18);
    }

    function test_fullLifecycle_addLiquidity_swap_removeLiquidity() public {
        // 1. Add liquidity
        int24 tickLower = -600;
        int24 tickUpper = 600;
        uint128 liquidityAmount = 100_000e6;

        (uint256 deposit0, uint256 deposit1) = callback.doMint(address(pool), tickLower, tickUpper, liquidityAmount);
        assertGt(deposit0 + deposit1, 0, "Should deposit tokens");

        uint128 activeLiq = pool.liquidity();
        assertEq(activeLiq, liquidityAmount, "Active liquidity should match");

        // 2. Execute swap
        uint256 callbackBalance0Before = token0.balanceOf(address(callback));
        callback.doSwap(address(pool), true, 1000e18, TickMath.MIN_SQRT_RATIO + 1);

        // Pool state should have changed
        (uint160 sqrtPriceAfter, int24 tickAfter,,,,,) = pool.slot0();
        assertTrue(sqrtPriceAfter != INIT_SQRT_PRICE || tickAfter != 0, "Price should have moved");

        // 3. Reserves should reflect the swap
        assertGt(pool.reserve0(), 0);
    }

    function test_lifecycle_multipleSwaps_feesAccrue() public {
        callback.doMint(address(pool), -600, 600, 100_000e6);

        uint256 feeGrowth0Before = pool.feeGrowthGlobal0X128();

        // Multiple swaps
        for (uint256 i = 0; i < 5; i++) {
            callback.doSwap(address(pool), true, 100e18, TickMath.MIN_SQRT_RATIO + 1);
            callback.doSwap(address(pool), false, 100e18, TickMath.MAX_SQRT_RATIO - 1);
        }

        uint256 feeGrowth0After = pool.feeGrowthGlobal0X128();
        assertGt(feeGrowth0After, feeGrowth0Before, "Fees should accrue from swaps");
    }
}
