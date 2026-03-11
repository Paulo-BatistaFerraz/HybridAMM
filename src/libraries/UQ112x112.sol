// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title UQ112x112
/// @notice 112-bit unsigned fixed-point number library (112 integer bits, 112 fractional bits)
/// @dev Used for TWAP price accumulation, compatible with Uniswap V2 oracle format.
///      A UQ112x112 number is stored as a uint224, with 112 bits for the integer part
///      and 112 bits for the fractional part.
library UQ112x112 {
    uint224 internal constant Q112 = 2 ** 112;
    uint224 internal constant MAX_UQ = type(uint224).max;

    error UQ112x112Overflow();

    /// @notice Encodes a uint112 as a UQ112x112 fixed-point number
    /// @param y The uint112 value to encode
    /// @return z The UQ112x112 representation
    function encode(uint112 y) internal pure returns (uint224 z) {
        z = uint224(y) * Q112;
    }

    /// @notice Divides a UQ112x112 by a uint112, returning a UQ112x112
    /// @param x The UQ112x112 numerator
    /// @param y The uint112 denominator
    /// @return z The UQ112x112 quotient
    function uqdiv(uint224 x, uint112 y) internal pure returns (uint224 z) {
        if (y == 0) revert UQ112x112Overflow();
        z = x / uint224(y);
    }

    /// @notice Multiplies a UQ112x112 by a uint112, returning a UQ112x112
    /// @param x The UQ112x112 value
    /// @param y The uint112 multiplier
    /// @return z The UQ112x112 product
    function uqmul(uint224 x, uint112 y) internal pure returns (uint224 z) {
        uint256 result = uint256(x) * uint256(y);
        if (result > MAX_UQ) revert UQ112x112Overflow();
        z = uint224(result);
    }

    /// @notice Decodes a UQ112x112 to its integer part (truncates)
    /// @param x The UQ112x112 value
    /// @return The integer part
    function decode(uint224 x) internal pure returns (uint112) {
        return uint112(x / Q112);
    }

    /// @notice Adds two UQ112x112 numbers
    /// @param x First UQ112x112
    /// @param y Second UQ112x112
    /// @return z Sum as UQ112x112
    function uqadd(uint224 x, uint224 y) internal pure returns (uint224 z) {
        uint256 result = uint256(x) + uint256(y);
        if (result > MAX_UQ) revert UQ112x112Overflow();
        z = uint224(result);
    }

    /// @notice Computes the fraction x/y as a UQ112x112
    /// @param x The numerator (uint112)
    /// @param y The denominator (uint112)
    /// @return The UQ112x112 fraction
    function fraction(uint112 x, uint112 y) internal pure returns (uint224) {
        if (y == 0) revert UQ112x112Overflow();
        return encode(x) / uint224(y);
    }
}
