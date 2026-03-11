// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title PoolImmutables
/// @notice Immutable pool configuration set at deployment
/// @dev These values are set once in the constructor and stored as immutables for gas efficiency
abstract contract PoolImmutables {
    /// @notice The first token of the pool (sorted by address)
    address public immutable token0;
    /// @notice The second token of the pool (sorted by address)
    address public immutable token1;
    /// @notice The fee tier in hundredths of a bip (e.g., 3000 = 0.3%)
    uint24 public immutable fee;
    /// @notice The tick spacing for this pool
    int24 public immutable tickSpacing;
    /// @notice The sigmoid steepness parameter for the hybrid curve (WAD)
    uint256 public immutable curveAlpha;
    /// @notice The sigmoid transition threshold (WAD)
    uint256 public immutable curveThreshold;
    /// @notice The maximum liquidity per tick
    uint128 public immutable maxLiquidityPerTick;
    /// @notice The factory address (used for access control)
    address public immutable factory;

    /// @notice Sets all immutable pool parameters
    /// @param _factory The factory address
    /// @param _token0 The first token (must be < _token1)
    /// @param _token1 The second token
    /// @param _fee The fee tier
    /// @param _tickSpacing The tick spacing
    /// @param _curveAlpha The sigmoid steepness
    /// @param _curveThreshold The sigmoid threshold
    constructor(
        address _factory,
        address _token0,
        address _token1,
        uint24 _fee,
        int24 _tickSpacing,
        uint256 _curveAlpha,
        uint256 _curveThreshold
    ) {
        factory = _factory;
        token0 = _token0;
        token1 = _token1;
        fee = _fee;
        tickSpacing = _tickSpacing;
        curveAlpha = _curveAlpha;
        curveThreshold = _curveThreshold;

        // Calculate max liquidity per tick based on tick spacing
        int24 minTick = (-887272 / _tickSpacing) * _tickSpacing;
        int24 maxTick = (887272 / _tickSpacing) * _tickSpacing;
        uint24 numTicks = uint24(int24((maxTick - minTick) / _tickSpacing)) + 1;
        maxLiquidityPerTick = type(uint128).max / uint128(numTicks);
    }
}
