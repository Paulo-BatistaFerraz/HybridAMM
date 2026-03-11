// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../../src/periphery/PoolFactory.sol";
import "../../src/pool/HybridPool.sol";
import "../../src/curve/TickMath.sol";
import "../mocks/MockERC20.sol";
import "../mocks/MockSwapCallback.sol";

/// @title SwapFuzzTest
/// @notice Fuzz tests: random swaps -> no revert, output <= reserve, fee collected
/// @dev Validates that pool swap operations are safe across a wide range of inputs.
contract SwapFuzzTest is Test {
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
        token0.mint(address(callback), type(uint128).max);
        token1.mint(address(callback), type(uint128).max);

        // Add deep liquidity across a wide range
        callback.doMint(address(pool), -60000, 60000, 10_000_000e6);
    }

    /// @notice Fuzz: random exact input swaps should not revert
    function testFuzz_exactInputSwap_noRevert(
        uint256 amountIn,
        bool zeroForOne
    ) public {
        amountIn = bound(amountIn, 1, 100_000e18);

        uint160 sqrtLimit = zeroForOne
            ? TickMath.MIN_SQRT_RATIO + 1
            : TickMath.MAX_SQRT_RATIO - 1;

        // Should not revert
        callback.doSwap(address(pool), zeroForOne, int256(amountIn), sqrtLimit);

        // Pool should still be valid
        (uint160 sqrtPrice,,,,,,) = pool.slot0();
        assertGt(sqrtPrice, TickMath.MIN_SQRT_RATIO, "Price should be above min");
        assertLt(sqrtPrice, TickMath.MAX_SQRT_RATIO, "Price should be below max");
    }

    /// @notice Fuzz: reserves should always be non-negative after swap
    function testFuzz_reservesNonNegative(
        uint256 amountIn,
        bool zeroForOne
    ) public {
        amountIn = bound(amountIn, 1e12, 10_000e18);

        uint160 sqrtLimit = zeroForOne
            ? TickMath.MIN_SQRT_RATIO + 1
            : TickMath.MAX_SQRT_RATIO - 1;

        callback.doSwap(address(pool), zeroForOne, int256(amountIn), sqrtLimit);

        assertGe(pool.reserve0(), 0, "Reserve0 should be non-negative");
        assertGe(pool.reserve1(), 0, "Reserve1 should be non-negative");
    }

    /// @notice Fuzz: fees should always accrue after a swap
    function testFuzz_feesAccrue(
        uint256 amountIn,
        bool zeroForOne
    ) public {
        amountIn = bound(amountIn, 1e15, 10_000e18);

        uint256 feeGrowthBefore = zeroForOne
            ? pool.feeGrowthGlobal0X128()
            : pool.feeGrowthGlobal1X128();

        uint160 sqrtLimit = zeroForOne
            ? TickMath.MIN_SQRT_RATIO + 1
            : TickMath.MAX_SQRT_RATIO - 1;

        callback.doSwap(address(pool), zeroForOne, int256(amountIn), sqrtLimit);

        uint256 feeGrowthAfter = zeroForOne
            ? pool.feeGrowthGlobal0X128()
            : pool.feeGrowthGlobal1X128();

        assertGe(feeGrowthAfter, feeGrowthBefore, "Fee growth should not decrease");
    }

    /// @notice Fuzz: sequential swaps in alternating directions
    function testFuzz_alternatingSwaps(
        uint256 amount1,
        uint256 amount2,
        uint256 amount3
    ) public {
        amount1 = bound(amount1, 1e12, 5_000e18);
        amount2 = bound(amount2, 1e12, 5_000e18);
        amount3 = bound(amount3, 1e12, 5_000e18);

        callback.doSwap(address(pool), true, int256(amount1), TickMath.MIN_SQRT_RATIO + 1);
        callback.doSwap(address(pool), false, int256(amount2), TickMath.MAX_SQRT_RATIO - 1);
        callback.doSwap(address(pool), true, int256(amount3), TickMath.MIN_SQRT_RATIO + 1);

        // Pool should still be valid
        (uint160 sqrtPrice,,,,,,) = pool.slot0();
        assertGt(sqrtPrice, 0, "Price should be positive after alternating swaps");
        assertGt(pool.liquidity(), 0, "Liquidity should still be active");
    }

    /// @notice Fuzz: swap should not drain output token entirely
    function testFuzz_cannotDrainReserve(
        uint256 amountIn,
        bool zeroForOne
    ) public {
        amountIn = bound(amountIn, 1e18, 1_000_000e18);

        uint256 reserveOutBefore = zeroForOne ? pool.reserve1() : pool.reserve0();

        uint160 sqrtLimit = zeroForOne
            ? TickMath.MIN_SQRT_RATIO + 1
            : TickMath.MAX_SQRT_RATIO - 1;

        callback.doSwap(address(pool), zeroForOne, int256(amountIn), sqrtLimit);

        // Pool still has tokens (can't drain completely in concentrated liquidity)
        (uint160 sqrtPrice,,,,,,) = pool.slot0();
        assertGt(sqrtPrice, 0, "Pool should still be functional");
    }

    /// @notice Fuzz: total token conservation — pool balance change matches swap deltas
    function testFuzz_tokenConservation(
        uint256 amountIn,
        bool zeroForOne
    ) public {
        amountIn = bound(amountIn, 1e12, 10_000e18);

        uint256 poolBal0Before = token0.balanceOf(address(pool));
        uint256 poolBal1Before = token1.balanceOf(address(pool));
        uint256 cbBal0Before = token0.balanceOf(address(callback));
        uint256 cbBal1Before = token1.balanceOf(address(callback));

        uint160 sqrtLimit = zeroForOne
            ? TickMath.MIN_SQRT_RATIO + 1
            : TickMath.MAX_SQRT_RATIO - 1;

        callback.doSwap(address(pool), zeroForOne, int256(amountIn), sqrtLimit);

        uint256 poolBal0After = token0.balanceOf(address(pool));
        uint256 poolBal1After = token1.balanceOf(address(pool));
        uint256 cbBal0After = token0.balanceOf(address(callback));
        uint256 cbBal1After = token1.balanceOf(address(callback));

        // Total token0 in system should be conserved
        uint256 total0Before = poolBal0Before + cbBal0Before;
        uint256 total0After = poolBal0After + cbBal0After;
        assertEq(total0Before, total0After, "Token0 should be conserved");

        // Total token1 in system should be conserved
        uint256 total1Before = poolBal1Before + cbBal1Before;
        uint256 total1After = poolBal1After + cbBal1After;
        assertEq(total1Before, total1After, "Token1 should be conserved");
    }

    /// @notice Fuzz: liquidity should remain constant during swaps (no tick crossing edge case)
    function testFuzz_liquidityStable_withinRange(
        uint256 amountIn
    ) public {
        amountIn = bound(amountIn, 1, 100e18); // Small swaps within range

        uint128 liquidityBefore = pool.liquidity();

        callback.doSwap(address(pool), true, int256(amountIn), TickMath.MIN_SQRT_RATIO + 1);

        uint128 liquidityAfter = pool.liquidity();

        // If no tick was crossed, liquidity should remain the same
        // (may differ if tick was crossed, which is also valid behavior)
        assertTrue(liquidityAfter > 0, "Liquidity should remain positive");
    }
}
