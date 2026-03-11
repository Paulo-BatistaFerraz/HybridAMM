// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title IOracle
/// @notice Interface for the TWAP oracle
interface IOracle {
    /// @notice An oracle observation at a point in time
    struct Observation {
        /// @dev The block timestamp of the observation
        uint32 blockTimestamp;
        /// @dev The tick cumulative value at the observation
        int56 tickCumulative;
        /// @dev The seconds per liquidity cumulative value (Q128.128)
        uint160 secondsPerLiquidityCumulativeX128;
        /// @dev Whether the observation has been initialized
        bool initialized;
    }

    /// @notice Returns oracle observations for given time offsets
    /// @param secondsAgos Array of seconds ago from current block timestamp
    /// @return tickCumulatives The cumulative tick values
    /// @return secondsPerLiquidityCumulativeX128s The cumulative seconds per liquidity
    function observe(uint32[] calldata secondsAgos)
        external
        view
        returns (int56[] memory tickCumulatives, uint160[] memory secondsPerLiquidityCumulativeX128s);

    /// @notice Write a new observation to the oracle
    /// @param tick The current tick
    /// @param liquidity The current liquidity
    /// @return observationIndex The index of the written observation
    /// @return observationCardinality The new observation cardinality
    function write(int24 tick, uint128 liquidity)
        external
        returns (uint16 observationIndex, uint16 observationCardinality);

    /// @notice Increase the maximum number of observations
    /// @param observationCardinalityNext The desired new cardinality
    function increaseObservationCardinalityNext(uint16 observationCardinalityNext) external;

    /// @notice Returns the TWAP tick over a period
    /// @param period The time period in seconds
    /// @return arithmeticMeanTick The time-weighted average tick
    /// @return harmonicMeanLiquidity The harmonic mean liquidity over the period
    function consult(uint32 period)
        external
        view
        returns (int24 arithmeticMeanTick, uint128 harmonicMeanLiquidity);

    event ObservationWritten(
        uint16 indexed index,
        uint32 blockTimestamp,
        int56 tickCumulative,
        uint160 secondsPerLiquidityCumulativeX128
    );

    event ObservationCardinalityIncreased(
        uint16 observationCardinalityOld,
        uint16 observationCardinalityNew
    );
}
