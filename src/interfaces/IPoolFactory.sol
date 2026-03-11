// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title IPoolFactory
/// @notice Interface for the pool factory — CREATE2 pool deployment and configuration
interface IPoolFactory {
    /// @notice Creates a new pool for the given token pair and fee tier
    /// @param tokenA The first token of the pool
    /// @param tokenB The second token of the pool
    /// @param fee The fee tier in hundredths of a bip
    /// @param alpha The sigmoid steepness parameter
    /// @param threshold The sigmoid transition threshold
    /// @return pool The address of the created pool
    function createPool(
        address tokenA,
        address tokenB,
        uint24 fee,
        uint256 alpha,
        uint256 threshold
    ) external returns (address pool);

    /// @notice Returns the pool address for a given pair and fee, or address(0) if it doesn't exist
    /// @param tokenA The first token
    /// @param tokenB The second token
    /// @param fee The fee tier
    /// @return pool The pool address
    function getPool(
        address tokenA,
        address tokenB,
        uint24 fee
    ) external view returns (address pool);

    /// @notice Enables a fee amount with the given tick spacing
    /// @param fee The fee amount to enable
    /// @param tickSpacing The tick spacing for this fee
    function enableFeeTier(uint24 fee, int24 tickSpacing) external;

    /// @notice Returns the tick spacing for a given fee amount, or 0 if not enabled
    /// @param fee The fee amount
    /// @return tickSpacing The tick spacing
    function feeAmountTickSpacing(uint24 fee) external view returns (int24 tickSpacing);

    /// @notice The factory owner
    function owner() external view returns (address);

    /// @notice Sets the default curve parameters for new pools
    /// @param alpha The default sigmoid steepness
    /// @param threshold The default sigmoid threshold
    function setDefaultCurveParams(uint256 alpha, uint256 threshold) external;

    event PoolCreated(
        address indexed token0,
        address indexed token1,
        uint24 indexed fee,
        int24 tickSpacing,
        address pool
    );

    event FeeTierEnabled(uint24 indexed fee, int24 indexed tickSpacing);
    event DefaultCurveParamsUpdated(uint256 alpha, uint256 threshold);
}
