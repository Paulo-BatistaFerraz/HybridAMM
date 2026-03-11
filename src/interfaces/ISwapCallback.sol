// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title ISwapCallback
/// @notice Callback interface for flash swaps — called on msg.sender after swap amounts are calculated
/// @dev Any contract that calls IHybridPool#swap must implement this interface
interface ISwapCallback {
    /// @notice Called to `msg.sender` after executing a swap via IHybridPool#swap
    /// @dev The caller of this method must be checked to be a HybridPool deployed by the canonical factory.
    ///      amount0Delta and amount1Delta can both be 0 if no tokens were swapped.
    /// @param amount0Delta The amount of token0 that was sent (negative) or must be received (positive) by the pool
    /// @param amount1Delta The amount of token1 that was sent (negative) or must be received (positive) by the pool
    /// @param data Any data passed through by the caller via the IHybridPool#swap call
    function swapCallback(
        int256 amount0Delta,
        int256 amount1Delta,
        bytes calldata data
    ) external;
}

/// @title IFlashCallback
/// @notice Callback interface for flash loans
/// @dev Any contract that calls IHybridPool#flash must implement this interface
interface IFlashCallback {
    /// @notice Called to `msg.sender` after transferring flash loan amounts
    /// @param fee0 The fee amount in token0 due to the pool
    /// @param fee1 The fee amount in token1 due to the pool
    /// @param data Any data passed through by the caller via the IHybridPool#flash call
    function flashCallback(
        uint256 fee0,
        uint256 fee1,
        bytes calldata data
    ) external;
}

/// @title IMintCallback
/// @notice Callback interface for minting liquidity
/// @dev Any contract that calls IHybridPool#mint must implement this interface
interface IMintCallback {
    /// @notice Called to `msg.sender` after minting liquidity
    /// @param amount0Owed The amount of token0 due to the pool
    /// @param amount1Owed The amount of token1 due to the pool
    /// @param data Any data passed through by the caller
    function mintCallback(
        uint256 amount0Owed,
        uint256 amount1Owed,
        bytes calldata data
    ) external;
}
