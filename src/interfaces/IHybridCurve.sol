// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title IHybridCurve
/// @notice Interface for the hybrid constant-sum/constant-product curve math
interface IHybridCurve {
    /// @notice Computes the output amount for a given input using the hybrid curve
    /// @param reserveIn The reserve of the input token
    /// @param reserveOut The reserve of the output token
    /// @param amountIn The input amount
    /// @return amountOut The output amount
    /// @return newWeight The sigmoid blend weight after the swap
    function getAmountOut(
        uint256 reserveIn,
        uint256 reserveOut,
        uint256 amountIn
    ) external view returns (uint256 amountOut, uint256 newWeight);

    /// @notice Computes the input amount for a desired output using the hybrid curve
    /// @param reserveIn The reserve of the input token
    /// @param reserveOut The reserve of the output token
    /// @param amountOut The desired output amount
    /// @return amountIn The required input amount
    function getAmountIn(
        uint256 reserveIn,
        uint256 reserveOut,
        uint256 amountOut
    ) external view returns (uint256 amountIn);

    /// @notice Computes the hybrid invariant K
    /// @param reserve0 The reserve of token0
    /// @param reserve1 The reserve of token1
    /// @param weight The current sigmoid blend weight
    /// @return k The hybrid invariant value
    function computeInvariant(
        uint256 reserve0,
        uint256 reserve1,
        uint256 weight
    ) external pure returns (uint256 k);

    /// @notice Verifies the invariant holds after a state change
    /// @param r0Before Reserve0 before
    /// @param r1Before Reserve1 before
    /// @param r0After Reserve0 after
    /// @param r1After Reserve1 after
    /// @return valid Whether the invariant is maintained
    function verifyInvariant(
        uint256 r0Before,
        uint256 r1Before,
        uint256 r0After,
        uint256 r1After
    ) external view returns (bool valid);

    /// @notice Gets the current sigmoid blend weight for given reserves
    /// @param reserve0 The reserve of token0
    /// @param reserve1 The reserve of token1
    /// @return weight The blend weight (WAD precision, 0 to 1e18)
    function getWeight(uint256 reserve0, uint256 reserve1) external view returns (uint256 weight);

    /// @notice Returns the curve alpha parameter (sigmoid steepness)
    function alpha() external view returns (uint256);

    /// @notice Returns the curve threshold parameter (transition point)
    function threshold() external view returns (uint256);
}
