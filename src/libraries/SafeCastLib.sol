// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title SafeCastLib
/// @notice Safe casting between uint and int types of various sizes
/// @dev Reverts with custom errors on overflow instead of using require strings
library SafeCastLib {
    error SafeCastOverflowUint160();
    error SafeCastOverflowUint128();
    error SafeCastOverflowUint112();
    error SafeCastOverflowUint96();
    error SafeCastOverflowUint64();
    error SafeCastOverflowUint32();
    error SafeCastOverflowUint16();
    error SafeCastOverflowUint8();
    error SafeCastOverflowInt256();
    error SafeCastOverflowInt128();
    error SafeCastOverflowInt56();
    error SafeCastOverflowInt24();
    error SafeCastUnderflowUint256();

    /// @notice Safely casts uint256 to uint160
    /// @param x The uint256 value
    /// @return y The uint160 value
    function toUint160(uint256 x) internal pure returns (uint160 y) {
        if (x > type(uint160).max) revert SafeCastOverflowUint160();
        y = uint160(x);
    }

    /// @notice Safely casts uint256 to uint128
    /// @param x The uint256 value
    /// @return y The uint128 value
    function toUint128(uint256 x) internal pure returns (uint128 y) {
        if (x > type(uint128).max) revert SafeCastOverflowUint128();
        y = uint128(x);
    }

    /// @notice Safely casts uint256 to uint112
    /// @param x The uint256 value
    /// @return y The uint112 value
    function toUint112(uint256 x) internal pure returns (uint112 y) {
        if (x > type(uint112).max) revert SafeCastOverflowUint112();
        y = uint112(x);
    }

    /// @notice Safely casts uint256 to uint96
    /// @param x The uint256 value
    /// @return y The uint96 value
    function toUint96(uint256 x) internal pure returns (uint96 y) {
        if (x > type(uint96).max) revert SafeCastOverflowUint96();
        y = uint96(x);
    }

    /// @notice Safely casts uint256 to uint64
    /// @param x The uint256 value
    /// @return y The uint64 value
    function toUint64(uint256 x) internal pure returns (uint64 y) {
        if (x > type(uint64).max) revert SafeCastOverflowUint64();
        y = uint64(x);
    }

    /// @notice Safely casts uint256 to uint32
    /// @param x The uint256 value
    /// @return y The uint32 value
    function toUint32(uint256 x) internal pure returns (uint32 y) {
        if (x > type(uint32).max) revert SafeCastOverflowUint32();
        y = uint32(x);
    }

    /// @notice Safely casts uint256 to uint16
    /// @param x The uint256 value
    /// @return y The uint16 value
    function toUint16(uint256 x) internal pure returns (uint16 y) {
        if (x > type(uint16).max) revert SafeCastOverflowUint16();
        y = uint16(x);
    }

    /// @notice Safely casts uint256 to uint8
    /// @param x The uint256 value
    /// @return y The uint8 value
    function toUint8(uint256 x) internal pure returns (uint8 y) {
        if (x > type(uint8).max) revert SafeCastOverflowUint8();
        y = uint8(x);
    }

    /// @notice Safely casts uint256 to int256
    /// @param x The uint256 value
    /// @return y The int256 value
    function toInt256(uint256 x) internal pure returns (int256 y) {
        if (x > uint256(type(int256).max)) revert SafeCastOverflowInt256();
        y = int256(x);
    }

    /// @notice Safely casts int256 to int128
    /// @param x The int256 value
    /// @return y The int128 value
    function toInt128(int256 x) internal pure returns (int128 y) {
        if (x < type(int128).min || x > type(int128).max) revert SafeCastOverflowInt128();
        y = int128(x);
    }

    /// @notice Safely casts int256 to int56
    /// @param x The int256 value
    /// @return y The int56 value
    function toInt56(int256 x) internal pure returns (int56 y) {
        if (x < type(int56).min || x > type(int56).max) revert SafeCastOverflowInt56();
        y = int56(x);
    }

    /// @notice Safely casts int256 to int24
    /// @param x The int256 value
    /// @return y The int24 value
    function toInt24(int256 x) internal pure returns (int24 y) {
        if (x < type(int24).min || x > type(int24).max) revert SafeCastOverflowInt24();
        y = int24(x);
    }

    /// @notice Safely casts int256 to uint256
    /// @param x The int256 value (must be non-negative)
    /// @return y The uint256 value
    function toUint256(int256 x) internal pure returns (uint256 y) {
        if (x < 0) revert SafeCastUnderflowUint256();
        y = uint256(x);
    }

    /// @notice Safely casts uint128 to int128
    /// @param x The uint128 value
    /// @return y The int128 value
    function toInt128FromUint(uint128 x) internal pure returns (int128 y) {
        if (x > uint128(type(int128).max)) revert SafeCastOverflowInt128();
        y = int128(x);
    }
}
