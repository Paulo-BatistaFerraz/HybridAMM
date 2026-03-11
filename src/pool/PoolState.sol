// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../libraries/FullMath.sol";
import "../libraries/SafeCastLib.sol";
import "../libraries/LiquidityMath.sol";

/// @title PoolState
/// @notice Manages the mutable state of a HybridPool
/// @dev Includes reserves, fee growth accumulators, protocol fees, tick state, and positions.
///      The Slot0 struct packs critical state into a single storage slot for gas efficiency.
abstract contract PoolState {
    using SafeCastLib for uint256;
    using SafeCastLib for int256;
    using LiquidityMath for uint128;

    /// @notice Packed state stored in a single slot
    struct Slot0 {
        /// @dev The current sqrt price (Q64.96)
        uint160 sqrtPriceX96;
        /// @dev The current tick
        int24 tick;
        /// @dev The most recently written observation index
        uint16 observationIndex;
        /// @dev The current observation array cardinality
        uint16 observationCardinality;
        /// @dev The next observation array cardinality to grow to
        uint16 observationCardinalityNext;
        /// @dev The protocol fee percentage (0-50, represents % of LP fee)
        uint8 feeProtocol;
        /// @dev Reentrancy lock
        bool unlocked;
    }

    /// @notice Information for each initialized tick
    struct TickInfo {
        /// @dev Total liquidity referencing this tick
        uint128 liquidityGross;
        /// @dev Amount of net liquidity added (subtracted) when crossing from left to right (right to left)
        int128 liquidityNet;
        /// @dev Fee growth per unit of liquidity on the other side of this tick (token0)
        uint256 feeGrowthOutside0X128;
        /// @dev Fee growth per unit of liquidity on the other side of this tick (token1)
        uint256 feeGrowthOutside1X128;
        /// @dev The cumulative tick value on the other side of the tick
        int56 tickCumulativeOutside;
        /// @dev The seconds per unit of liquidity on the other side (Q128)
        uint160 secondsPerLiquidityOutsideX128;
        /// @dev The seconds spent on the other side of the tick
        uint32 secondsOutside;
        /// @dev Whether the tick has been initialized
        bool initialized;
    }

    /// @notice Information for each liquidity position
    struct PositionInfo {
        /// @dev The amount of liquidity owned by this position
        uint128 liquidity;
        /// @dev Fee growth per unit of liquidity inside the position's tick range (token0), as of the last mint/burn/collect
        uint256 feeGrowthInside0LastX128;
        /// @dev Fee growth per unit of liquidity inside the position's tick range (token1)
        uint256 feeGrowthInside1LastX128;
        /// @dev The accumulated uncollected token0 fees
        uint128 tokensOwed0;
        /// @dev The accumulated uncollected token1 fees
        uint128 tokensOwed1;
    }

    /// @notice The packed pool state
    Slot0 public slot0;

    /// @notice The global fee growth of token0 per unit of liquidity (Q128.128)
    uint256 public feeGrowthGlobal0X128;

    /// @notice The global fee growth of token1 per unit of liquidity (Q128.128)
    uint256 public feeGrowthGlobal1X128;

    /// @notice The accumulated protocol fees for token0
    uint128 public protocolFees0;

    /// @notice The accumulated protocol fees for token1
    uint128 public protocolFees1;

    /// @notice The currently active liquidity
    uint128 public liquidity;

    /// @notice Virtual reserve of token0 (for hybrid curve calculation)
    uint256 public reserve0;

    /// @notice Virtual reserve of token1 (for hybrid curve calculation)
    uint256 public reserve1;

    /// @notice Tick state mapping
    mapping(int24 => TickInfo) public ticks;

    /// @notice Position state mapping (key = keccak256(owner, tickLower, tickUpper))
    mapping(bytes32 => PositionInfo) public positions;

    /// @notice Tick bitmap for efficient next-tick lookup
    mapping(int16 => uint256) public tickBitmap;

    /// @notice Computes the position key
    /// @param owner The position owner
    /// @param tickLower The lower tick
    /// @param tickUpper The upper tick
    /// @return key The position key
    function _positionKey(
        address owner,
        int24 tickLower,
        int24 tickUpper
    ) internal pure returns (bytes32 key) {
        key = keccak256(abi.encodePacked(owner, tickLower, tickUpper));
    }

    /// @notice Updates a position and returns the amounts owed
    /// @param owner The position owner
    /// @param tickLower The lower tick
    /// @param tickUpper The upper tick
    /// @param liquidityDelta The change in liquidity
    /// @return position The updated position info
    function _updatePosition(
        address owner,
        int24 tickLower,
        int24 tickUpper,
        int128 liquidityDelta
    ) internal returns (PositionInfo storage position) {
        bytes32 key = _positionKey(owner, tickLower, tickUpper);
        position = positions[key];

        // Compute fee growth inside the position
        (uint256 feeGrowthInside0X128, uint256 feeGrowthInside1X128) = _getFeeGrowthInside(
            tickLower, tickUpper
        );

        // Update tokens owed from accumulated fees
        if (position.liquidity > 0) {
            uint128 tokensOwed0 = uint128(
                FullMath.mulDiv(
                    feeGrowthInside0X128 - position.feeGrowthInside0LastX128,
                    position.liquidity,
                    1 << 128
                )
            );
            uint128 tokensOwed1 = uint128(
                FullMath.mulDiv(
                    feeGrowthInside1X128 - position.feeGrowthInside1LastX128,
                    position.liquidity,
                    1 << 128
                )
            );

            if (tokensOwed0 > 0) position.tokensOwed0 += tokensOwed0;
            if (tokensOwed1 > 0) position.tokensOwed1 += tokensOwed1;
        }

        // Update liquidity
        if (liquidityDelta != 0) {
            position.liquidity = LiquidityMath.addDelta(position.liquidity, liquidityDelta);
        }

        // Update fee growth checkpoints
        position.feeGrowthInside0LastX128 = feeGrowthInside0X128;
        position.feeGrowthInside1LastX128 = feeGrowthInside1X128;
    }

    /// @notice Computes fee growth inside a tick range
    /// @param tickLower The lower tick
    /// @param tickUpper The upper tick
    /// @return feeGrowthInside0X128 Fee growth inside for token0
    /// @return feeGrowthInside1X128 Fee growth inside for token1
    function _getFeeGrowthInside(
        int24 tickLower,
        int24 tickUpper
    ) internal view returns (uint256 feeGrowthInside0X128, uint256 feeGrowthInside1X128) {
        int24 tickCurrent = slot0.tick;
        TickInfo storage lower = ticks[tickLower];
        TickInfo storage upper = ticks[tickUpper];

        // Fee growth below the lower tick
        uint256 feeGrowthBelow0X128;
        uint256 feeGrowthBelow1X128;
        if (tickCurrent >= tickLower) {
            feeGrowthBelow0X128 = lower.feeGrowthOutside0X128;
            feeGrowthBelow1X128 = lower.feeGrowthOutside1X128;
        } else {
            feeGrowthBelow0X128 = feeGrowthGlobal0X128 - lower.feeGrowthOutside0X128;
            feeGrowthBelow1X128 = feeGrowthGlobal1X128 - lower.feeGrowthOutside1X128;
        }

        // Fee growth above the upper tick
        uint256 feeGrowthAbove0X128;
        uint256 feeGrowthAbove1X128;
        if (tickCurrent < tickUpper) {
            feeGrowthAbove0X128 = upper.feeGrowthOutside0X128;
            feeGrowthAbove1X128 = upper.feeGrowthOutside1X128;
        } else {
            feeGrowthAbove0X128 = feeGrowthGlobal0X128 - upper.feeGrowthOutside0X128;
            feeGrowthAbove1X128 = feeGrowthGlobal1X128 - upper.feeGrowthOutside1X128;
        }

        // Fee growth inside = global - below - above
        feeGrowthInside0X128 = feeGrowthGlobal0X128 - feeGrowthBelow0X128 - feeGrowthAbove0X128;
        feeGrowthInside1X128 = feeGrowthGlobal1X128 - feeGrowthBelow1X128 - feeGrowthAbove1X128;
    }

    /// @notice Updates reserves after a swap
    /// @param amount0Delta The change in token0 reserve (positive = increase)
    /// @param amount1Delta The change in token1 reserve (positive = increase)
    function _updateReserves(int256 amount0Delta, int256 amount1Delta) internal {
        if (amount0Delta > 0) {
            reserve0 += uint256(amount0Delta);
        } else if (amount0Delta < 0) {
            reserve0 -= uint256(-amount0Delta);
        }

        if (amount1Delta > 0) {
            reserve1 += uint256(amount1Delta);
        } else if (amount1Delta < 0) {
            reserve1 -= uint256(-amount1Delta);
        }
    }
}
