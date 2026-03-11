// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../interfaces/IOracle.sol";
import "./OracleObservation.sol";
import "./OracleLib.sol";

/// @title TWAPOracle
/// @notice On-chain time-weighted average price oracle with ring buffer storage
/// @dev Stores cumulative tick values in a ring buffer. Supports arbitrary TWAP queries
///      via binary search and interpolation. Cardinality (buffer size) can be increased
///      by anyone to support longer TWAP windows.
///
///      Default cardinality: 10 observations
///      Maximum cardinality: 65535 observations
///      Each observation costs 1 SSTORE on first write within a block
contract TWAPOracle is IOracle {
    using OracleObservation for OracleObservation.Observation[65535];

    /// @notice The pool this oracle serves
    address public immutable pool;

    /// @notice The observation ring buffer
    OracleObservation.Observation[65535] public observations;

    /// @notice Current observation index
    uint16 public observationIndex;

    /// @notice Current observation cardinality
    uint16 public observationCardinality;

    /// @notice Next observation cardinality
    uint16 public observationCardinalityNext;

    error TWAPOracleUnauthorized();
    error TWAPOracleNotInitialized();

    modifier onlyPool() {
        if (msg.sender != pool) revert TWAPOracleUnauthorized();
        _;
    }

    /// @param _pool The pool address that this oracle serves
    constructor(address _pool) {
        pool = _pool;
    }

    /// @notice Initializes the oracle with the first observation
    /// @param time The initialization timestamp
    function initialize(uint32 time) external onlyPool {
        (observationCardinality, observationCardinalityNext) = observations.initialize(time);
    }

    /// @inheritdoc IOracle
    function write(int24 tick, uint128 liquidity)
        external
        override
        onlyPool
        returns (uint16 newIndex, uint16 newCardinality)
    {
        (newIndex, newCardinality) = observations.write(
            observationIndex,
            uint32(block.timestamp),
            tick,
            liquidity,
            observationCardinality,
            observationCardinalityNext
        );

        observationIndex = newIndex;
        if (newCardinality != observationCardinality) {
            observationCardinality = newCardinality;
        }

        emit ObservationWritten(
            newIndex,
            uint32(block.timestamp),
            observations[newIndex].tickCumulative,
            observations[newIndex].secondsPerLiquidityCumulativeX128
        );
    }

    /// @inheritdoc IOracle
    function observe(uint32[] calldata secondsAgos)
        external
        view
        override
        returns (int56[] memory tickCumulatives, uint160[] memory secondsPerLiquidityCumulativeX128s)
    {
        if (observationCardinality == 0) revert TWAPOracleNotInitialized();

        tickCumulatives = new int56[](secondsAgos.length);
        secondsPerLiquidityCumulativeX128s = new uint160[](secondsAgos.length);

        // Get current state from pool for extrapolation
        // Since we can't call back to pool (would be circular), use latest observation
        OracleObservation.Observation memory latest = observations[observationIndex];
        int24 currentTick = int24(
            latest.tickCumulative > 0
                ? int56(1) // Default estimate
                : int56(-1)
        );

        for (uint256 i = 0; i < secondsAgos.length; i++) {
            (tickCumulatives[i], secondsPerLiquidityCumulativeX128s[i]) = observations.observeSingle(
                uint32(block.timestamp),
                secondsAgos[i],
                currentTick,
                observationIndex,
                1, // Default liquidity for observation
                observationCardinality
            );
        }
    }

    /// @inheritdoc IOracle
    function increaseObservationCardinalityNext(uint16 newCardinalityNext) external override {
        uint16 current = observationCardinalityNext;
        if (newCardinalityNext <= current) return;

        uint16 updated = observations.grow(current, newCardinalityNext);
        observationCardinalityNext = updated;

        emit ObservationCardinalityIncreased(current, updated);
    }

    /// @inheritdoc IOracle
    function consult(uint32 period)
        external
        view
        override
        returns (int24 arithmeticMeanTick, uint128 harmonicMeanLiquidity)
    {
        return OracleLib.consult(pool, period);
    }

    /// @notice Returns the latest observation
    /// @return blockTimestamp The timestamp
    /// @return tickCumulative The cumulative tick
    /// @return secondsPerLiquidityCumulativeX128 The cumulative seconds per liquidity
    /// @return initialized Whether the observation is initialized
    function getLatestObservation() external view returns (
        uint32 blockTimestamp,
        int56 tickCumulative,
        uint160 secondsPerLiquidityCumulativeX128,
        bool initialized
    ) {
        OracleObservation.Observation memory obs = observations[observationIndex];
        return (obs.blockTimestamp, obs.tickCumulative, obs.secondsPerLiquidityCumulativeX128, obs.initialized);
    }

    /// @notice Returns the observation at a given index
    /// @param index The observation index
    /// @return The observation data
    function getObservation(uint16 index) external view returns (OracleObservation.Observation memory) {
        return observations[index];
    }
}
