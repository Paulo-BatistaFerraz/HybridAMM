// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "./BitMath.sol";

/// @title TickBitmap
/// @notice Bitmap tracking which ticks have been initialized with liquidity
/// @dev Uses 256-bit words where each bit represents one tick (compressed by tickSpacing).
///      Enables O(1) next-initialized-tick lookup during swap execution.
library TickBitmap {
    error TickBitmapTickNotSpaced();

    /// @notice Computes the position in the bitmap for a given tick
    /// @param tick The tick for which to compute the position
    /// @return wordPos The key in the mapping
    /// @return bitPos The bit position within the word
    function position(int24 tick) private pure returns (int16 wordPos, uint8 bitPos) {
        wordPos = int16(tick >> 8);
        bitPos = uint8(int8(tick % 256));
    }

    /// @notice Flips the initialized state for a given tick
    /// @dev Tick must be divisible by tickSpacing
    /// @param self The mapping in which to flip the tick
    /// @param tick The tick to flip
    /// @param tickSpacing The spacing between usable ticks
    function flipTick(
        mapping(int16 => uint256) storage self,
        int24 tick,
        int24 tickSpacing
    ) internal {
        if (tick % tickSpacing != 0) revert TickBitmapTickNotSpaced();
        (int16 wordPos, uint8 bitPos) = position(tick / tickSpacing);
        uint256 mask = 1 << bitPos;
        self[wordPos] ^= mask;
    }

    /// @notice Returns the next initialized tick within one word, searching left (decreasing)
    ///         or right (increasing) from the given tick
    /// @param self The mapping in which to search
    /// @param tick The starting tick (exclusive for lte=false, inclusive for lte=true)
    /// @param tickSpacing The spacing between usable ticks
    /// @param lte Whether to search for the next initialized tick to the left (less than or equal)
    /// @return next The next initialized tick in the direction
    /// @return initialized Whether the next tick is initialized
    function nextInitializedTickWithinOneWord(
        mapping(int16 => uint256) storage self,
        int24 tick,
        int24 tickSpacing,
        bool lte
    ) internal view returns (int24 next, bool initialized) {
        int24 compressed = tick / tickSpacing;
        if (tick < 0 && tick % tickSpacing != 0) compressed--; // round towards negative infinity

        if (lte) {
            (int16 wordPos, uint8 bitPos) = position(compressed);
            // All the 1s at or to the right of the current bitPos
            uint256 mask = (1 << bitPos) - 1 + (1 << bitPos);
            uint256 masked = self[wordPos] & mask;

            // If there are no initialized ticks to the right of or at the current tick, return rightmost in the word
            initialized = masked != 0;
            // Overflow/underflow is possible but prevented externally by limiting both tickSpacing and tick
            next = initialized
                ? (compressed - int24(uint24(bitPos - BitMath.mostSignificantBit(masked)))) * tickSpacing
                : (compressed - int24(uint24(bitPos))) * tickSpacing;
        } else {
            // Start from the word of the next tick, since the current tick state doesn't matter
            (int16 wordPos, uint8 bitPos) = position(compressed + 1);
            // All the 1s at or to the left of the bitPos
            uint256 mask = ~((1 << bitPos) - 1);
            uint256 masked = self[wordPos] & mask;

            // If there are no initialized ticks to the left of the current tick, return leftmost in the word
            initialized = masked != 0;
            next = initialized
                ? (compressed + 1 + int24(uint24(BitMath.leastSignificantBit(masked) - bitPos))) * tickSpacing
                : (compressed + 1 + int24(uint24(type(uint8).max - bitPos))) * tickSpacing;
        }
    }

    /// @notice Checks if a tick is initialized in the bitmap
    /// @param self The mapping to check
    /// @param tick The tick to check
    /// @param tickSpacing The spacing between usable ticks
    /// @return Whether the tick is initialized
    function isInitialized(
        mapping(int16 => uint256) storage self,
        int24 tick,
        int24 tickSpacing
    ) internal view returns (bool) {
        if (tick % tickSpacing != 0) return false;
        (int16 wordPos, uint8 bitPos) = position(tick / tickSpacing);
        return (self[wordPos] & (1 << bitPos)) != 0;
    }
}
