// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../../src/periphery/PoolFactory.sol";
import "../../src/pool/HybridPool.sol";
import "../../src/curve/TickMath.sol";
import "../mocks/MockERC20.sol";
import "../mocks/MockSwapCallback.sol";
import "./handlers/SwapHandler.sol";
import "./handlers/LiquidityHandler.sol";
import "./handlers/OracleHandler.sol";

/// @title InvariantBase
/// @notice Base setup contract for invariant tests
/// @dev Provides shared setup, ghost variables, and assertion helpers for all
///      invariant tests. Deploys pool, handlers, and configures target contracts.
abstract contract InvariantBase is Test {
    PoolFactory public factory;
    HybridPool public pool;
    MockERC20 public token0;
    MockERC20 public token1;
    MockSwapCallback public callback;

    SwapHandler public swapHandler;
    LiquidityHandler public liquidityHandler;
    OracleHandler public oracleHandler;

    uint160 constant INIT_SQRT_PRICE = 79228162514264337593543950336;

    function _deployBase() internal {
        factory = new PoolFactory();
        MockERC20 a = new MockERC20("Token A", "A", 18);
        MockERC20 b = new MockERC20("Token B", "B", 18);
        (token0, token1) = address(a) < address(b) ? (a, b) : (b, a);

        address poolAddr = factory.createPool(address(token0), address(token1), 3000, 10e18, 8e17);
        pool = HybridPool(poolAddr);
        pool.initialize(INIT_SQRT_PRICE);

        // Increase cardinality for oracle tests
        pool.increaseObservationCardinalityNext(20);

        callback = new MockSwapCallback(address(token0), address(token1));
        token0.mint(address(callback), type(uint128).max);
        token1.mint(address(callback), type(uint128).max);

        // Add initial liquidity
        callback.doMint(address(pool), -60000, 60000, 10_000_000e6);

        // Deploy handlers
        swapHandler = new SwapHandler(pool, callback, token0, token1);
        liquidityHandler = new LiquidityHandler(pool, callback, token0, token1);
        oracleHandler = new OracleHandler(pool, callback);
    }

    // ============ Assertion Helpers ============

    /// @notice Asserts that the pool price is within valid bounds
    function assertPoolPriceValid() internal view {
        (uint160 sqrtPrice,,,,,,) = pool.slot0();
        assertTrue(
            sqrtPrice > TickMath.MIN_SQRT_RATIO && sqrtPrice < TickMath.MAX_SQRT_RATIO,
            "Pool price should be within valid bounds"
        );
    }

    /// @notice Asserts that pool token balances match reserves
    function assertBalancesMatchReserves() internal view {
        uint256 actualBal0 = token0.balanceOf(address(pool));
        uint256 actualBal1 = token1.balanceOf(address(pool));

        // Pool actual balance should be >= tracked reserves
        // (could be greater due to protocol fees or direct transfers)
        assertGe(actualBal0, pool.reserve0(), "Token0 balance should be >= reserve0");
        assertGe(actualBal1, pool.reserve1(), "Token1 balance should be >= reserve1");
    }

    /// @notice Asserts that the pool is not in a locked state
    function assertPoolUnlocked() internal view {
        (,,,,,, bool unlocked) = pool.slot0();
        assertTrue(unlocked, "Pool should be unlocked");
    }

    /// @notice Asserts that fee growth is non-decreasing
    function assertFeeGrowthNonDecreasing(
        uint256 feeGrowth0Before,
        uint256 feeGrowth1Before
    ) internal view {
        assertGe(pool.feeGrowthGlobal0X128(), feeGrowth0Before, "Fee growth 0 should not decrease");
        assertGe(pool.feeGrowthGlobal1X128(), feeGrowth1Before, "Fee growth 1 should not decrease");
    }

    /// @notice Returns total system token balance (pool + callback)
    function totalSystemBalance() internal view returns (uint256 total0, uint256 total1) {
        total0 = token0.balanceOf(address(pool)) + token0.balanceOf(address(callback));
        total1 = token1.balanceOf(address(pool)) + token1.balanceOf(address(callback));
    }
}
