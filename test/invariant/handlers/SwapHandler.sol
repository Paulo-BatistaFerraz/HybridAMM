// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../../../src/pool/HybridPool.sol";
import "../../../src/curve/TickMath.sol";
import "../../mocks/MockERC20.sol";
import "../../mocks/MockSwapCallback.sol";

/// @title SwapHandler
/// @notice Invariant test actor: executes random swaps in both directions
/// @dev Used by the invariant test framework to generate random valid swap sequences.
///      Tracks ghost variables for post-invariant assertion.
contract SwapHandler is Test {
    HybridPool public pool;
    MockSwapCallback public callback;
    MockERC20 public token0;
    MockERC20 public token1;

    /// @notice Ghost variable: total number of successful swaps
    uint256 public ghost_swapCount;

    /// @notice Ghost variable: total token0 fees collected (approximation via feeGrowth)
    uint256 public ghost_totalFeeGrowth0;

    /// @notice Ghost variable: total token1 fees collected
    uint256 public ghost_totalFeeGrowth1;

    /// @notice Ghost variable: tracks if any swap reverted unexpectedly
    uint256 public ghost_revertCount;

    constructor(
        HybridPool _pool,
        MockSwapCallback _callback,
        MockERC20 _token0,
        MockERC20 _token1
    ) {
        pool = _pool;
        callback = _callback;
        token0 = _token0;
        token1 = _token1;
    }

    /// @notice Execute a swap with bounded random parameters
    /// @param zeroForOne Direction of the swap
    /// @param amountSeed Seed for the swap amount
    function swap(bool zeroForOne, uint256 amountSeed) external {
        uint256 amountIn = bound(amountSeed, 1e12, 10_000e18);

        uint160 sqrtLimit = zeroForOne
            ? TickMath.MIN_SQRT_RATIO + 1
            : TickMath.MAX_SQRT_RATIO - 1;

        uint256 feeGrowth0Before = pool.feeGrowthGlobal0X128();
        uint256 feeGrowth1Before = pool.feeGrowthGlobal1X128();

        try callback.doSwap(address(pool), zeroForOne, int256(amountIn), sqrtLimit) {
            ghost_swapCount++;

            // Track fee growth
            ghost_totalFeeGrowth0 = pool.feeGrowthGlobal0X128();
            ghost_totalFeeGrowth1 = pool.feeGrowthGlobal1X128();
        } catch {
            ghost_revertCount++;
        }
    }

    /// @notice Execute a swap of a specific bounded size
    /// @param amountSeed Seed for the swap amount
    function swapSmall(uint256 amountSeed) external {
        uint256 amountIn = bound(amountSeed, 1, 100e18);

        try callback.doSwap(address(pool), true, int256(amountIn), TickMath.MIN_SQRT_RATIO + 1) {
            ghost_swapCount++;
        } catch {
            ghost_revertCount++;
        }
    }

    /// @notice Execute a swap in the reverse direction
    /// @param amountSeed Seed for the swap amount
    function swapReverse(uint256 amountSeed) external {
        uint256 amountIn = bound(amountSeed, 1e12, 5_000e18);

        try callback.doSwap(address(pool), false, int256(amountIn), TickMath.MAX_SQRT_RATIO - 1) {
            ghost_swapCount++;
        } catch {
            ghost_revertCount++;
        }
    }
}
