// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../../../src/pool/HybridPool.sol";
import "../../../src/curve/TickMath.sol";
import "../../mocks/MockSwapCallback.sol";

/// @title OracleHandler
/// @notice Invariant test actor: advance time, observe TWAP, verify oracle consistency
/// @dev Simulates the passage of time and oracle observations to verify
///      TWAP oracle properties under random conditions.
contract OracleHandler is Test {
    HybridPool public pool;
    MockSwapCallback public callback;

    /// @notice Ghost variable: total time advanced
    uint256 public ghost_totalTimeAdvanced;

    /// @notice Ghost variable: number of successful observations
    uint256 public ghost_observeCount;

    /// @notice Ghost variable: number of time warps executed
    uint256 public ghost_warpCount;

    /// @notice Ghost variable: last observed tick cumulative
    int56 public ghost_lastTickCumulative;

    /// @notice Ghost variable: track minimum tick seen
    int24 public ghost_minTick;

    /// @notice Ghost variable: track maximum tick seen
    int24 public ghost_maxTick;

    constructor(
        HybridPool _pool,
        MockSwapCallback _callback
    ) {
        pool = _pool;
        callback = _callback;
        ghost_minTick = type(int24).max;
        ghost_maxTick = type(int24).min;
    }

    /// @notice Advance time by a random amount
    /// @param timeDelta Seed for time advancement
    function advanceTime(uint256 timeDelta) external {
        timeDelta = bound(timeDelta, 1, 3600); // 1 second to 1 hour

        vm.warp(block.timestamp + timeDelta);
        ghost_totalTimeAdvanced += timeDelta;
        ghost_warpCount++;
    }

    /// @notice Advance time and execute a swap to write an observation
    /// @param timeDelta Seed for time advancement
    /// @param swapAmount Seed for swap amount
    /// @param direction Swap direction
    function advanceTimeAndSwap(
        uint256 timeDelta,
        uint256 swapAmount,
        bool direction
    ) external {
        timeDelta = bound(timeDelta, 1, 600);
        swapAmount = bound(swapAmount, 1e12, 1000e18);

        vm.warp(block.timestamp + timeDelta);
        ghost_totalTimeAdvanced += timeDelta;
        ghost_warpCount++;

        uint160 sqrtLimit = direction
            ? TickMath.MIN_SQRT_RATIO + 1
            : TickMath.MAX_SQRT_RATIO - 1;

        try callback.doSwap(address(pool), direction, int256(swapAmount), sqrtLimit) {
            // Track tick bounds
            (, int24 currentTick,,,,,) = pool.slot0();
            if (currentTick < ghost_minTick) ghost_minTick = currentTick;
            if (currentTick > ghost_maxTick) ghost_maxTick = currentTick;
        } catch {
            // Expected for edge cases
        }
    }

    /// @notice Query current observation
    function observeCurrent() external {
        uint32[] memory secondsAgos = new uint32[](1);
        secondsAgos[0] = 0;

        try pool.observe(secondsAgos) returns (
            int56[] memory tickCumulatives,
            uint160[] memory
        ) {
            ghost_lastTickCumulative = tickCumulatives[0];
            ghost_observeCount++;
        } catch {
            // May fail if not enough observations
        }
    }

    /// @notice Query a historical observation
    /// @param secondsAgoSeed Seed for how far back to look
    function observeHistorical(uint256 secondsAgoSeed) external {
        uint256 secondsAgo = bound(secondsAgoSeed, 1, ghost_totalTimeAdvanced > 0 ? ghost_totalTimeAdvanced : 1);

        uint32[] memory secondsAgos = new uint32[](1);
        secondsAgos[0] = uint32(secondsAgo);

        try pool.observe(secondsAgos) returns (
            int56[] memory tickCumulatives,
            uint160[] memory
        ) {
            ghost_observeCount++;
        } catch {
            // Expected if observation window is insufficient
        }
    }

    /// @notice Increase observation cardinality
    /// @param cardinalitySeed Seed for cardinality value
    function increaseCardinality(uint256 cardinalitySeed) external {
        uint16 cardinality = uint16(bound(cardinalitySeed, 2, 100));

        pool.increaseObservationCardinalityNext(cardinality);
    }
}
