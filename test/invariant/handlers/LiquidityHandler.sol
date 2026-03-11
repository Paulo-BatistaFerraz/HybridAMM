// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../../../src/pool/HybridPool.sol";
import "../../../src/curve/TickMath.sol";
import "../../mocks/MockERC20.sol";
import "../../mocks/MockSwapCallback.sol";

/// @title LiquidityHandler
/// @notice Invariant test actor: random add/remove liquidity operations
/// @dev Tracks ghost variables for position management and token accounting.
contract LiquidityHandler is Test {
    HybridPool public pool;
    MockSwapCallback public callback;
    MockERC20 public token0;
    MockERC20 public token1;

    int24 constant TICK_SPACING = 60;

    /// @notice Ghost variable: total mints executed
    uint256 public ghost_mintCount;

    /// @notice Ghost variable: total burns executed
    uint256 public ghost_burnCount;

    /// @notice Ghost variable: current total liquidity added by this handler
    uint128 public ghost_totalLiquidityAdded;

    /// @notice Ghost variable: current total liquidity removed
    uint128 public ghost_totalLiquidityRemoved;

    /// @notice Ghost variable: total token0 deposited
    uint256 public ghost_totalDeposited0;

    /// @notice Ghost variable: total token1 deposited
    uint256 public ghost_totalDeposited1;

    /// @notice Track positions for removal
    struct PositionRecord {
        int24 tickLower;
        int24 tickUpper;
        uint128 liquidity;
    }

    PositionRecord[] public positionRecords;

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

    /// @notice Add liquidity at a random valid tick range
    /// @param tickLowerSeed Seed for lower tick
    /// @param tickUpperSeed Seed for upper tick
    /// @param liquiditySeed Seed for liquidity amount
    function addLiquidity(
        int24 tickLowerSeed,
        int24 tickUpperSeed,
        uint256 liquiditySeed
    ) external {
        uint128 liquidityAmount = uint128(bound(liquiditySeed, 1e6, 1e12));

        // Compute valid tick range
        int24 tickLower = _alignTick(tickLowerSeed, -6000);
        int24 tickUpper = _alignTick(tickUpperSeed, tickLower + TICK_SPACING);

        if (tickLower >= tickUpper) {
            tickUpper = tickLower + TICK_SPACING;
        }

        // Cap to valid bounds
        if (tickLower < -60000) tickLower = -60000;
        if (tickUpper > 60000) tickUpper = 60000;
        if (tickLower >= tickUpper) return;

        try callback.doMint(address(pool), tickLower, tickUpper, liquidityAmount) returns (
            uint256 amount0,
            uint256 amount1
        ) {
            ghost_mintCount++;
            ghost_totalLiquidityAdded += liquidityAmount;
            ghost_totalDeposited0 += amount0;
            ghost_totalDeposited1 += amount1;

            // Record position for potential removal
            positionRecords.push(PositionRecord({
                tickLower: tickLower,
                tickUpper: tickUpper,
                liquidity: liquidityAmount
            }));
        } catch {
            // Expected for certain edge cases
        }
    }

    /// @notice Remove liquidity from an existing position
    /// @param indexSeed Seed for selecting which position to remove
    function removeLiquidity(uint256 indexSeed) external {
        if (positionRecords.length == 0) return;

        uint256 index = indexSeed % positionRecords.length;
        PositionRecord memory record = positionRecords[index];

        // Remove from array by swapping with last
        positionRecords[index] = positionRecords[positionRecords.length - 1];
        positionRecords.pop();

        vm.prank(address(callback));
        try pool.burn(record.tickLower, record.tickUpper, record.liquidity) {
            ghost_burnCount++;
            ghost_totalLiquidityRemoved += record.liquidity;

            // Collect
            vm.prank(address(callback));
            pool.collect(
                address(callback),
                record.tickLower,
                record.tickUpper,
                type(uint128).max,
                type(uint128).max
            );
        } catch {
            // Position may have already been removed
        }
    }

    /// @notice Add liquidity at a standard range (in-range)
    /// @param liquiditySeed Seed for liquidity amount
    function addStandardLiquidity(uint256 liquiditySeed) external {
        uint128 liquidityAmount = uint128(bound(liquiditySeed, 1e6, 1e12));

        try callback.doMint(address(pool), -600, 600, liquidityAmount) returns (
            uint256 amount0,
            uint256 amount1
        ) {
            ghost_mintCount++;
            ghost_totalLiquidityAdded += liquidityAmount;
            ghost_totalDeposited0 += amount0;
            ghost_totalDeposited1 += amount1;

            positionRecords.push(PositionRecord({
                tickLower: -600,
                tickUpper: 600,
                liquidity: liquidityAmount
            }));
        } catch {
            // Expected for certain edge cases
        }
    }

    /// @notice Returns the number of tracked positions
    function positionCount() external view returns (uint256) {
        return positionRecords.length;
    }

    // ============ Internal ============

    function _alignTick(int24 raw, int24 minVal) internal pure returns (int24) {
        if (raw < minVal) raw = minVal;
        int24 aligned = (raw / TICK_SPACING) * TICK_SPACING;
        if (aligned < minVal) aligned += TICK_SPACING;
        return aligned;
    }
}
