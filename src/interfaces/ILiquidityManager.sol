// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title ILiquidityManager
/// @notice Interface for adding/removing liquidity and managing LP positions
interface ILiquidityManager {
    /// @notice Parameters for adding liquidity
    struct AddLiquidityParams {
        address token0;
        address token1;
        uint24 fee;
        int24 tickLower;
        int24 tickUpper;
        uint256 amount0Desired;
        uint256 amount1Desired;
        uint256 amount0Min;
        uint256 amount1Min;
        address recipient;
        uint256 deadline;
    }

    /// @notice Parameters for removing liquidity
    struct RemoveLiquidityParams {
        uint256 tokenId;
        uint128 liquidity;
        uint256 amount0Min;
        uint256 amount1Min;
        uint256 deadline;
    }

    /// @notice Add liquidity to a pool position
    /// @param params The parameters for adding liquidity
    /// @return tokenId The NFT token ID (0 if full-range ERC-20)
    /// @return liquidity The amount of liquidity added
    /// @return amount0 The amount of token0 deposited
    /// @return amount1 The amount of token1 deposited
    function addLiquidity(AddLiquidityParams calldata params)
        external
        payable
        returns (uint256 tokenId, uint128 liquidity, uint256 amount0, uint256 amount1);

    /// @notice Remove liquidity from a pool position
    /// @param params The parameters for removing liquidity
    /// @return amount0 The amount of token0 withdrawn
    /// @return amount1 The amount of token1 withdrawn
    function removeLiquidity(RemoveLiquidityParams calldata params)
        external
        returns (uint256 amount0, uint256 amount1);

    /// @notice Collect accumulated fees for a position
    /// @param tokenId The NFT token ID
    /// @param recipient The address to receive the fees
    /// @param amount0Max The max amount of token0 fees to collect
    /// @param amount1Max The max amount of token1 fees to collect
    /// @return amount0 The amount of token0 fees collected
    /// @return amount1 The amount of token1 fees collected
    function collectFees(
        uint256 tokenId,
        address recipient,
        uint128 amount0Max,
        uint128 amount1Max
    ) external returns (uint256 amount0, uint256 amount1);

    /// @notice Increase liquidity in an existing position
    /// @param tokenId The NFT token ID
    /// @param amount0Desired The desired amount of token0 to add
    /// @param amount1Desired The desired amount of token1 to add
    /// @param amount0Min The minimum amount of token0
    /// @param amount1Min The minimum amount of token1
    /// @param deadline The transaction deadline
    /// @return liquidity The new liquidity amount
    /// @return amount0 The amount of token0 added
    /// @return amount1 The amount of token1 added
    function increaseLiquidity(
        uint256 tokenId,
        uint256 amount0Desired,
        uint256 amount1Desired,
        uint256 amount0Min,
        uint256 amount1Min,
        uint256 deadline
    ) external payable returns (uint128 liquidity, uint256 amount0, uint256 amount1);

    event LiquidityAdded(
        address indexed provider,
        address indexed pool,
        uint256 tokenId,
        uint128 liquidity,
        uint256 amount0,
        uint256 amount1
    );

    event LiquidityRemoved(
        address indexed provider,
        address indexed pool,
        uint256 tokenId,
        uint128 liquidity,
        uint256 amount0,
        uint256 amount1
    );

    event FeesCollected(
        address indexed owner,
        uint256 tokenId,
        uint256 amount0,
        uint256 amount1
    );
}
