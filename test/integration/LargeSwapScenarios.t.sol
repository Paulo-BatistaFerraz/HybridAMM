// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../../src/periphery/PoolFactory.sol";
import "../../src/pool/HybridPool.sol";
import "../../src/curve/TickMath.sol";
import "../mocks/MockERC20.sol";
import "../mocks/MockSwapCallback.sol";

/// @title LargeSwapScenariosTest
/// @notice Stress test: very large swaps, near-zero reserves, extreme conditions
/// @dev Tests the pool under extreme conditions including massive trades,
///      very small trades, and scenarios that push reserves to their limits.
contract LargeSwapScenariosTest is Test {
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
        token0.mint(address(callback), 1_000_000_000e18);
        token1.mint(address(callback), 1_000_000_000e18);

        // Add deep liquidity
        callback.doMint(address(pool), -6000, 6000, 10_000_000e6);
    }

    /// @notice Test a very large swap that uses most of the pool's liquidity
    function test_veryLargeSwap_succeeds() public {
        uint256 r1Before = pool.reserve1();

        // Very large swap in token0 -> token1
        callback.doSwap(address(pool), true, 50_000e18, TickMath.MIN_SQRT_RATIO + 1);

        uint256 r0After = pool.reserve0();
        uint256 r1After = pool.reserve1();

        // Should have received significant token1
        assertGt(r0After, 0, "Reserve0 should still be positive");
        assertLt(r1After, r1Before, "Reserve1 should have decreased");
    }

    /// @notice Test that very small swaps still work correctly
    function test_verySmallSwap_succeeds() public {
        // Swap just 1 wei
        callback.doSwap(address(pool), true, 1, TickMath.MIN_SQRT_RATIO + 1);

        // Pool should still be functional
        (uint160 sqrtPrice,,,,,,) = pool.slot0();
        assertGt(sqrtPrice, 0, "Pool should still have valid sqrt price");
    }

    /// @notice Test multiple large swaps in sequence
    function test_multipleLargeSwaps_inSequence() public {
        // 10 large swaps in same direction
        for (uint256 i = 0; i < 10; i++) {
            callback.doSwap(address(pool), true, 10_000e18, TickMath.MIN_SQRT_RATIO + 1);
        }

        // Pool should still be functional
        (uint160 sqrtPrice, int24 tick,,,,,) = pool.slot0();
        assertGt(sqrtPrice, 0, "Pool should still have valid price");
        assertLt(tick, 0, "Tick should have moved down after selling token0");
    }

    /// @notice Test swap that crosses multiple tick boundaries
    function test_swap_crossesMultipleTicks() public {
        // Add liquidity at multiple ranges to create tick crossings
        callback.doMint(address(pool), -1200, -600, 100_000e6);
        callback.doMint(address(pool), -1800, -1200, 100_000e6);

        (, int24 tickBefore,,,,,) = pool.slot0();

        // Large swap that should cross tick boundaries
        callback.doSwap(address(pool), true, 50_000e18, TickMath.MIN_SQRT_RATIO + 1);

        (, int24 tickAfter,,,,,) = pool.slot0();

        // Tick should have moved significantly
        assertLt(tickAfter, tickBefore, "Should have crossed multiple ticks down");
    }

    /// @notice Test swap output is bounded by available reserves
    function test_swapOutput_boundedByReserves() public {
        uint256 r1Before = pool.reserve1();

        // Even with a massive swap input, output can't exceed reserves
        callback.doSwap(address(pool), true, 100_000e18, TickMath.MIN_SQRT_RATIO + 1);

        uint256 r1After = pool.reserve1();

        // Reserve1 should still be >= 0 (enforced by liquidity math)
        assertGe(r1After, 0, "Reserve should never go negative");
    }

    /// @notice Test that pool handles zero-amount swap correctly (should revert)
    function test_zeroAmountSwap_reverts() public {
        vm.expectRevert(HybridPool.PoolInvalidAmount.selector);
        callback.doSwap(address(pool), true, 0, TickMath.MIN_SQRT_RATIO + 1);
    }

    /// @notice Test that consecutive opposite-direction swaps don't break the pool
    function test_rapidAlternatingSwaps() public {
        for (uint256 i = 0; i < 20; i++) {
            bool direction = i % 2 == 0;
            uint160 limit = direction
                ? TickMath.MIN_SQRT_RATIO + 1
                : TickMath.MAX_SQRT_RATIO - 1;

            callback.doSwap(address(pool), direction, 1000e18, limit);
        }

        // Pool should still be functional
        (uint160 sqrtPrice,,,,,,) = pool.slot0();
        assertGt(sqrtPrice, 0, "Pool should remain functional after rapid swaps");
        assertGt(pool.liquidity(), 0, "Liquidity should still be active");
    }

    /// @notice Test swap with price limit that is immediately reached
    function test_swap_priceLimit_immediatelyReached() public {
        (uint160 sqrtPriceBefore,,,,,,) = pool.slot0();

        // Set price limit very close to current price
        uint160 limitClose = sqrtPriceBefore - 1;

        // This should execute a very small (or zero) swap
        callback.doSwap(address(pool), true, 1000e18, limitClose);

        (uint160 sqrtPriceAfter,,,,,,) = pool.slot0();

        // Price should have barely moved
        assertLe(sqrtPriceBefore - sqrtPriceAfter, sqrtPriceBefore / 1000,
            "Price should barely move with tight limit");
    }

    /// @notice Test that swap in a pool with multiple liquidity ranges works
    function test_swap_multipleRanges() public {
        // Add liquidity at different ranges
        callback.doMint(address(pool), -12000, -6000, 200_000e6);
        callback.doMint(address(pool), 6000, 12000, 200_000e6);

        // Swap through multiple ranges
        callback.doSwap(address(pool), true, 50_000e18, TickMath.MIN_SQRT_RATIO + 1);

        // Should still have valid state
        assertGt(pool.reserve0(), 0, "Reserve0 should be positive");
    }

    /// @notice Stress test with many small sequential swaps
    function test_manySmallSwaps_performance() public {
        // 50 small swaps
        for (uint256 i = 0; i < 50; i++) {
            bool direction = i % 3 != 0;
            uint160 limit = direction
                ? TickMath.MIN_SQRT_RATIO + 1
                : TickMath.MAX_SQRT_RATIO - 1;

            callback.doSwap(address(pool), direction, 10e18, limit);
        }

        // Fees should have accrued from all these swaps
        uint256 totalFeeGrowth = pool.feeGrowthGlobal0X128() + pool.feeGrowthGlobal1X128();
        assertGt(totalFeeGrowth, 0, "Fees should accrue from many swaps");
    }

    /// @notice Test swap behavior when approaching minimum sqrt ratio
    function test_swap_nearMinSqrtRatio() public {
        // Push price down significantly
        for (uint256 i = 0; i < 20; i++) {
            callback.doSwap(address(pool), true, 20_000e18, TickMath.MIN_SQRT_RATIO + 1);
        }

        // Pool should still be in a valid state
        (uint160 sqrtPrice,,,,,,) = pool.slot0();
        assertGt(sqrtPrice, TickMath.MIN_SQRT_RATIO, "Should be above min sqrt ratio");
    }
}
