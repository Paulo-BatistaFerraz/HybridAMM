// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title OracleObservation
/// @notice Observation struct and ring buffer management for the TWAP oracle
/// @dev Each observation records a cumulative tick and seconds-per-liquidity value.
///      Observations are stored in a ring buffer for space efficiency. Older observations
///      are overwritten when the buffer wraps around. Binary search is used for historical lookups.
library OracleObservation {
    /// @notice An oracle observation at a point in time
    struct Observation {
        /// @dev The block timestamp of the observation
        uint32 blockTimestamp;
        /// @dev The tick cumulative value (tick * seconds elapsed since pool creation)
        int56 tickCumulative;
        /// @dev Cumulative seconds per liquidity (Q128.128), used for liquidity-weighted TWAP
        uint160 secondsPerLiquidityCumulativeX128;
        /// @dev Whether this observation has been initialized
        bool initialized;
    }

    /// @notice Transforms the last observation into a new one, given the time elapsed and current values
    /// @param last The previous observation
    /// @param blockTimestamp The current block timestamp
    /// @param tick The current tick
    /// @param liquidity The current active liquidity
    /// @return observation The new observation
    function transform(
        Observation memory last,
        uint32 blockTimestamp,
        int24 tick,
        uint128 liquidity
    ) internal pure returns (Observation memory observation) {
        uint32 delta = blockTimestamp - last.blockTimestamp;

        observation = Observation({
            blockTimestamp: blockTimestamp,
            tickCumulative: last.tickCumulative + int56(tick) * int56(int32(delta)),
            secondsPerLiquidityCumulativeX128: last.secondsPerLiquidityCumulativeX128
                + (liquidity > 0 ? uint160((uint256(delta) << 128) / liquidity) : 0),
            initialized: true
        });
    }

    /// @notice Initializes the first observation
    /// @param self The observation array
    /// @param time The initialization timestamp
    /// @return cardinality The initial cardinality (1)
    /// @return cardinalityNext The initial cardinalityNext (1)
    function initialize(
        Observation[65535] storage self,
        uint32 time
    ) internal returns (uint16 cardinality, uint16 cardinalityNext) {
        self[0] = Observation({
            blockTimestamp: time,
            tickCumulative: 0,
            secondsPerLiquidityCumulativeX128: 0,
            initialized: true
        });
        return (1, 1);
    }

    /// @notice Writes a new observation, overwriting the oldest if the buffer is full
    /// @param self The observation array
    /// @param index The current observation index
    /// @param blockTimestamp The current timestamp
    /// @param tick The current tick
    /// @param liquidity The current active liquidity
    /// @param cardinality The current cardinality
    /// @param cardinalityNext The next cardinality
    /// @return indexUpdated The new observation index
    /// @return cardinalityUpdated The updated cardinality
    function write(
        Observation[65535] storage self,
        uint16 index,
        uint32 blockTimestamp,
        int24 tick,
        uint128 liquidity,
        uint16 cardinality,
        uint16 cardinalityNext
    ) internal returns (uint16 indexUpdated, uint16 cardinalityUpdated) {
        Observation memory last = self[index];

        // Only write if the timestamp is different from the last observation
        if (last.blockTimestamp == blockTimestamp) {
            return (index, cardinality);
        }

        // Update cardinality if we have room to grow
        if (cardinalityNext > cardinality && index == (cardinality - 1)) {
            cardinalityUpdated = cardinalityNext;
        } else {
            cardinalityUpdated = cardinality;
        }

        indexUpdated = (index + 1) % cardinalityUpdated;

        self[indexUpdated] = transform(last, blockTimestamp, tick, liquidity);
    }

    /// @notice Grows the observation array to accommodate more observations
    /// @param self The observation array
    /// @param current The current cardinalityNext
    /// @param next The desired new cardinalityNext
    /// @return The actual new cardinalityNext
    function grow(
        Observation[65535] storage self,
        uint16 current,
        uint16 next
    ) internal returns (uint16) {
        if (next <= current) return current;

        // Initialize the new slots
        for (uint16 i = current; i < next; i++) {
            self[i].blockTimestamp = 1; // Non-zero to mark as growable
        }

        return next;
    }

    /// @notice Binary search for the observations surrounding a target timestamp
    /// @param self The observation array
    /// @param time The current timestamp
    /// @param target The target timestamp to find
    /// @param tick The current tick (for extrapolation)
    /// @param index The current observation index
    /// @param liquidity The current liquidity
    /// @param cardinality The current cardinality
    /// @return beforeOrAt The observation at or before the target
    /// @return atOrAfter The observation at or after the target
    function binarySearch(
        Observation[65535] storage self,
        uint32 time,
        uint32 target,
        int24 tick,
        uint16 index,
        uint128 liquidity,
        uint16 cardinality
    ) internal view returns (Observation memory beforeOrAt, Observation memory atOrAfter) {
        uint256 l = (index + 1) % cardinality; // Oldest observation
        uint256 r = l + cardinality - 1; // Newest (= index)
        uint256 i;

        while (true) {
            i = (l + r) / 2;

            beforeOrAt = self[i % cardinality];

            if (!beforeOrAt.initialized) {
                l = i + 1;
                continue;
            }

            atOrAfter = self[(i + 1) % cardinality];

            bool targetAtOrAfter = beforeOrAt.blockTimestamp <= target;

            if (targetAtOrAfter && atOrAfter.blockTimestamp > target) {
                // Found the surrounding observations
                return (beforeOrAt, atOrAfter);
            }

            if (!targetAtOrAfter) {
                r = i - 1;
            } else {
                l = i + 1;
            }

            // Safety: if we've searched the entire range
            if (l > r) break;
        }

        // If we get here, extrapolate from the latest observation
        beforeOrAt = self[index];
        atOrAfter = transform(beforeOrAt, time, tick, liquidity);
    }

    /// @notice Observes the cumulative values at a given seconds ago
    /// @param self The observation array
    /// @param time Current block timestamp
    /// @param secondsAgo Seconds in the past to observe
    /// @param tick Current tick
    /// @param index Current observation index
    /// @param liquidity Current liquidity
    /// @param cardinality Current cardinality
    /// @return tickCumulative The cumulative tick at the target time
    /// @return secondsPerLiquidityCumulativeX128 The cumulative seconds per liquidity
    function observeSingle(
        Observation[65535] storage self,
        uint32 time,
        uint32 secondsAgo,
        int24 tick,
        uint16 index,
        uint128 liquidity,
        uint16 cardinality
    ) internal view returns (int56 tickCumulative, uint160 secondsPerLiquidityCumulativeX128) {
        if (secondsAgo == 0) {
            Observation memory last = self[index];
            if (last.blockTimestamp != time) {
                Observation memory current = transform(last, time, tick, liquidity);
                return (current.tickCumulative, current.secondsPerLiquidityCumulativeX128);
            }
            return (last.tickCumulative, last.secondsPerLiquidityCumulativeX128);
        }

        uint32 target = time - secondsAgo;

        (Observation memory beforeOrAt, Observation memory atOrAfter) = binarySearch(
            self, time, target, tick, index, liquidity, cardinality
        );

        if (target == beforeOrAt.blockTimestamp) {
            return (beforeOrAt.tickCumulative, beforeOrAt.secondsPerLiquidityCumulativeX128);
        }

        if (target == atOrAfter.blockTimestamp) {
            return (atOrAfter.tickCumulative, atOrAfter.secondsPerLiquidityCumulativeX128);
        }

        // Interpolate
        uint32 observationTimeDelta = atOrAfter.blockTimestamp - beforeOrAt.blockTimestamp;
        uint32 targetDelta = target - beforeOrAt.blockTimestamp;

        tickCumulative = beforeOrAt.tickCumulative
            + ((atOrAfter.tickCumulative - beforeOrAt.tickCumulative)
                * int56(int32(targetDelta))) / int56(int32(observationTimeDelta));

        secondsPerLiquidityCumulativeX128 = beforeOrAt.secondsPerLiquidityCumulativeX128
            + uint160(
                (uint256(atOrAfter.secondsPerLiquidityCumulativeX128 - beforeOrAt.secondsPerLiquidityCumulativeX128)
                    * targetDelta) / observationTimeDelta
            );
    }
}
