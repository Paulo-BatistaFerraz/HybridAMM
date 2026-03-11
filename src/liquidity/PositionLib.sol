// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../libraries/FullMath.sol";

/// @title PositionLib
/// @notice Pure math library for concentrated liquidity position calculations
/// @dev Computes fee growth inside tick ranges and tokens owed to positions
library PositionLib {
    uint256 internal constant Q128 = 1 << 128;

    /// @notice Computes the fee growth accumulated inside a tick range
    /// @param tickLower The lower tick of the position
    /// @param tickUpper The upper tick of the position
    /// @param tickCurrent The current tick of the pool
    /// @param feeGrowthGlobal0X128 Global fee growth for token0
    /// @param feeGrowthGlobal1X128 Global fee growth for token1
    /// @param feeGrowthOutsideLower0X128 Fee growth outside the lower tick for token0
    /// @param feeGrowthOutsideLower1X128 Fee growth outside the lower tick for token1
    /// @param feeGrowthOutsideUpper0X128 Fee growth outside the upper tick for token0
    /// @param feeGrowthOutsideUpper1X128 Fee growth outside the upper tick for token1
    /// @return feeGrowthInside0X128 Fee growth inside for token0
    /// @return feeGrowthInside1X128 Fee growth inside for token1
    function getFeeGrowthInside(
        int24 tickLower,
        int24 tickUpper,
        int24 tickCurrent,
        uint256 feeGrowthGlobal0X128,
        uint256 feeGrowthGlobal1X128,
        uint256 feeGrowthOutsideLower0X128,
        uint256 feeGrowthOutsideLower1X128,
        uint256 feeGrowthOutsideUpper0X128,
        uint256 feeGrowthOutsideUpper1X128
    ) internal pure returns (uint256 feeGrowthInside0X128, uint256 feeGrowthInside1X128) {
        // Calculate fee growth below lower tick
        uint256 feeGrowthBelow0X128;
        uint256 feeGrowthBelow1X128;
        if (tickCurrent >= tickLower) {
            feeGrowthBelow0X128 = feeGrowthOutsideLower0X128;
            feeGrowthBelow1X128 = feeGrowthOutsideLower1X128;
        } else {
            feeGrowthBelow0X128 = feeGrowthGlobal0X128 - feeGrowthOutsideLower0X128;
            feeGrowthBelow1X128 = feeGrowthGlobal1X128 - feeGrowthOutsideLower1X128;
        }

        // Calculate fee growth above upper tick
        uint256 feeGrowthAbove0X128;
        uint256 feeGrowthAbove1X128;
        if (tickCurrent < tickUpper) {
            feeGrowthAbove0X128 = feeGrowthOutsideUpper0X128;
            feeGrowthAbove1X128 = feeGrowthOutsideUpper1X128;
        } else {
            feeGrowthAbove0X128 = feeGrowthGlobal0X128 - feeGrowthOutsideUpper0X128;
            feeGrowthAbove1X128 = feeGrowthGlobal1X128 - feeGrowthOutsideUpper1X128;
        }

        // Fee growth inside = global - below - above (using unchecked for underflow wrapping)
        unchecked {
            feeGrowthInside0X128 = feeGrowthGlobal0X128 - feeGrowthBelow0X128 - feeGrowthAbove0X128;
            feeGrowthInside1X128 = feeGrowthGlobal1X128 - feeGrowthBelow1X128 - feeGrowthAbove1X128;
        }
    }

    /// @notice Computes tokens owed to a position from fee growth
    /// @param feeGrowthInsideDelta The change in fee growth inside since last checkpoint
    /// @param positionLiquidity The position's liquidity
    /// @return tokensOwed The tokens owed to the position
    function getTokensOwed(
        uint256 feeGrowthInsideDelta,
        uint128 positionLiquidity
    ) internal pure returns (uint128 tokensOwed) {
        tokensOwed = uint128(FullMath.mulDiv(feeGrowthInsideDelta, positionLiquidity, Q128));
    }

    /// @notice Computes position key from owner and tick range
    /// @param owner The position owner address
    /// @param tickLower The lower tick
    /// @param tickUpper The upper tick
    /// @return key The position key
    function computePositionKey(
        address owner,
        int24 tickLower,
        int24 tickUpper
    ) internal pure returns (bytes32 key) {
        key = keccak256(abi.encodePacked(owner, tickLower, tickUpper));
    }

    /// @notice Validates a tick range
    /// @param tickLower The lower tick
    /// @param tickUpper The upper tick
    /// @param tickSpacing The required tick spacing
    /// @return valid Whether the range is valid
    function validateTickRange(
        int24 tickLower,
        int24 tickUpper,
        int24 tickSpacing
    ) internal pure returns (bool valid) {
        if (tickLower >= tickUpper) return false;
        if (tickLower < -887272 || tickUpper > 887272) return false;
        if (tickLower % tickSpacing != 0 || tickUpper % tickSpacing != 0) return false;
        return true;
    }
}
