// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "./FullMath.sol";

/// @title FixedPointMath
/// @notice Q64.96 and Q128.128 fixed-point arithmetic for AMM price and fee calculations
/// @dev Q64.96 means 64 bits for the integer part and 96 bits for the fractional part
library FixedPointMath {
    /// @dev The resolution for Q64.96 fixed-point numbers
    uint256 internal constant Q96 = 1 << 96;
    /// @dev The resolution for Q128.128 fixed-point numbers
    uint256 internal constant Q128 = 1 << 128;
    /// @dev WAD precision (18 decimals)
    uint256 internal constant WAD = 1e18;
    /// @dev Half WAD for rounding
    uint256 internal constant HALF_WAD = 5e17;
    /// @dev Maximum value for Q64.96
    uint256 internal constant MAX_Q96 = type(uint160).max;

    error FixedPointOverflow();
    error FixedPointDivisionByZero();

    /// @notice Multiplies two Q64.96 numbers
    /// @param a First Q64.96 number
    /// @param b Second Q64.96 number
    /// @return result The Q64.96 product
    function mulQ96(uint256 a, uint256 b) internal pure returns (uint256 result) {
        result = FullMath.mulDiv(a, b, Q96);
    }

    /// @notice Divides two Q64.96 numbers
    /// @param a Numerator in Q64.96
    /// @param b Denominator in Q64.96
    /// @return result The Q64.96 quotient
    function divQ96(uint256 a, uint256 b) internal pure returns (uint256 result) {
        if (b == 0) revert FixedPointDivisionByZero();
        result = FullMath.mulDiv(a, Q96, b);
    }

    /// @notice Converts a regular uint256 to Q64.96
    /// @param x The integer value
    /// @return The Q64.96 representation
    function toQ96(uint256 x) internal pure returns (uint256) {
        if (x > type(uint256).max / Q96) revert FixedPointOverflow();
        return x * Q96;
    }

    /// @notice Converts a Q64.96 number back to a regular uint256 (truncates)
    /// @param x The Q64.96 value
    /// @return The integer part
    function fromQ96(uint256 x) internal pure returns (uint256) {
        return x / Q96;
    }

    /// @notice Converts a Q64.96 number back to uint256 with rounding
    /// @param x The Q64.96 value
    /// @return The rounded integer
    function fromQ96RoundUp(uint256 x) internal pure returns (uint256) {
        uint256 result = x / Q96;
        if (x % Q96 > 0) result++;
        return result;
    }

    /// @notice Multiplies two WAD numbers (18 decimal fixed point)
    /// @param a First WAD number
    /// @param b Second WAD number
    /// @return The WAD product
    function mulWad(uint256 a, uint256 b) internal pure returns (uint256) {
        return FullMath.mulDiv(a, b, WAD);
    }

    /// @notice Multiplies two WAD numbers with rounding up
    /// @param a First WAD number
    /// @param b Second WAD number
    /// @return The WAD product, rounded up
    function mulWadUp(uint256 a, uint256 b) internal pure returns (uint256) {
        return FullMath.mulDivRoundingUp(a, b, WAD);
    }

    /// @notice Divides two WAD numbers
    /// @param a Numerator in WAD
    /// @param b Denominator in WAD
    /// @return The WAD quotient
    function divWad(uint256 a, uint256 b) internal pure returns (uint256) {
        if (b == 0) revert FixedPointDivisionByZero();
        return FullMath.mulDiv(a, WAD, b);
    }

    /// @notice Divides two WAD numbers with rounding up
    /// @param a Numerator in WAD
    /// @param b Denominator in WAD
    /// @return The WAD quotient, rounded up
    function divWadUp(uint256 a, uint256 b) internal pure returns (uint256) {
        if (b == 0) revert FixedPointDivisionByZero();
        return FullMath.mulDivRoundingUp(a, WAD, b);
    }

    /// @notice Multiplies two Q128.128 numbers
    /// @param a First Q128.128 number
    /// @param b Second Q128.128 number
    /// @return The Q128.128 product
    function mulQ128(uint256 a, uint256 b) internal pure returns (uint256) {
        return FullMath.mulDiv(a, b, Q128);
    }

    /// @notice Divides two Q128.128 numbers
    /// @param a Numerator in Q128.128
    /// @param b Denominator in Q128.128
    /// @return The Q128.128 quotient
    function divQ128(uint256 a, uint256 b) internal pure returns (uint256) {
        if (b == 0) revert FixedPointDivisionByZero();
        return FullMath.mulDiv(a, Q128, b);
    }

    /// @notice Converts a WAD value to Q96
    /// @param wadValue The value in WAD (1e18)
    /// @return The value in Q96
    function wadToQ96(uint256 wadValue) internal pure returns (uint256) {
        return FullMath.mulDiv(wadValue, Q96, WAD);
    }

    /// @notice Converts a Q96 value to WAD
    /// @param q96Value The value in Q96
    /// @return The value in WAD
    function q96ToWad(uint256 q96Value) internal pure returns (uint256) {
        return FullMath.mulDiv(q96Value, WAD, Q96);
    }

    /// @notice Safe minimum of two values
    /// @param a First value
    /// @param b Second value
    /// @return The smaller value
    function min(uint256 a, uint256 b) internal pure returns (uint256) {
        return a < b ? a : b;
    }

    /// @notice Safe maximum of two values
    /// @param a First value
    /// @param b Second value
    /// @return The larger value
    function max(uint256 a, uint256 b) internal pure returns (uint256) {
        return a > b ? a : b;
    }

    /// @notice Calculates the square root of a Q96 number
    /// @param x The Q96 value
    /// @return y The square root in Q96
    function sqrtQ96(uint256 x) internal pure returns (uint256 y) {
        // Babylonian method for square root
        if (x == 0) return 0;
        // Scale up by Q96 before sqrt to maintain precision
        uint256 scaled = x * Q96;
        y = scaled;
        uint256 z = (scaled + 1) / 2;
        while (z < y) {
            y = z;
            z = (scaled / z + z) / 2;
        }
    }
}
