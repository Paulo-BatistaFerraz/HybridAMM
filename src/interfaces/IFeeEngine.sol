// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title IFeeEngine
/// @notice Interface for dynamic fee calculation based on market conditions
interface IFeeEngine {
    /// @notice Calculates the dynamic fee for a swap
    /// @param reserve0 Current reserve of token0
    /// @param reserve1 Current reserve of token1
    /// @param lastPrice The previous swap price
    /// @param currentPrice The current price after this swap
    /// @return feeBps The dynamic fee in basis points (1 BPS = 0.01%)
    function getDynamicFee(
        uint256 reserve0,
        uint256 reserve1,
        uint256 lastPrice,
        uint256 currentPrice
    ) external view returns (uint24 feeBps);

    /// @notice Returns the base fee for the pool
    /// @return The base fee in BPS
    function baseFee() external view returns (uint24);

    /// @notice Returns the minimum fee
    /// @return The minimum fee in BPS
    function minFee() external view returns (uint24);

    /// @notice Returns the maximum fee
    /// @return The maximum fee in BPS
    function maxFee() external view returns (uint24);

    /// @notice Returns the current estimated volatility
    /// @return volBps The volatility in basis points
    function getVolatility() external view returns (uint256 volBps);

    /// @notice Updates the volatility tracker with a new price observation
    /// @param currentPrice The latest price
    function updateVolatility(uint256 currentPrice) external;

    event FeeUpdated(uint24 oldBaseFee, uint24 newBaseFee);
    event VolatilityUpdated(uint256 newVolatility);
}
