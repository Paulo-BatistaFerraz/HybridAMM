// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title PoolEvents
/// @notice All events emitted by the HybridPool
/// @dev Centralized event definitions for consistent ABI encoding
abstract contract PoolEvents {
    /// @notice Emitted on every swap
    /// @param sender The address that initiated the swap
    /// @param recipient The address that received the output
    /// @param amount0 The delta of token0 (positive = received by pool, negative = sent by pool)
    /// @param amount1 The delta of token1
    /// @param sqrtPriceX96 The sqrt price after the swap
    /// @param liquidity The active liquidity after the swap
    /// @param tick The tick after the swap
    event Swap(
        address indexed sender,
        address indexed recipient,
        int256 amount0,
        int256 amount1,
        uint160 sqrtPriceX96,
        uint128 liquidity,
        int24 tick
    );

    /// @notice Emitted when liquidity is minted (added)
    /// @param sender The address that called mint
    /// @param owner The address that owns the position
    /// @param tickLower The lower tick of the position
    /// @param tickUpper The upper tick of the position
    /// @param amount The amount of liquidity minted
    /// @param amount0 The amount of token0 deposited
    /// @param amount1 The amount of token1 deposited
    event Mint(
        address sender,
        address indexed owner,
        int24 indexed tickLower,
        int24 indexed tickUpper,
        uint128 amount,
        uint256 amount0,
        uint256 amount1
    );

    /// @notice Emitted when liquidity is burned (removed)
    /// @param owner The address that owns the position
    /// @param tickLower The lower tick
    /// @param tickUpper The upper tick
    /// @param amount The amount of liquidity burned
    /// @param amount0 The amount of token0 owed
    /// @param amount1 The amount of token1 owed
    event Burn(
        address indexed owner,
        int24 indexed tickLower,
        int24 indexed tickUpper,
        uint128 amount,
        uint256 amount0,
        uint256 amount1
    );

    /// @notice Emitted when tokens are collected from a position
    /// @param owner The position owner
    /// @param recipient The address that received the tokens
    /// @param tickLower The lower tick
    /// @param tickUpper The upper tick
    /// @param amount0 The amount of token0 collected
    /// @param amount1 The amount of token1 collected
    event Collect(
        address indexed owner,
        address recipient,
        int24 indexed tickLower,
        int24 indexed tickUpper,
        uint128 amount0,
        uint128 amount1
    );

    /// @notice Emitted on flash loan execution
    /// @param sender The address that initiated the flash loan
    /// @param recipient The address that received the tokens
    /// @param amount0 The amount of token0 flashed
    /// @param amount1 The amount of token1 flashed
    /// @param paid0 The amount of token0 paid back (including fee)
    /// @param paid1 The amount of token1 paid back (including fee)
    event Flash(
        address indexed sender,
        address indexed recipient,
        uint256 amount0,
        uint256 amount1,
        uint256 paid0,
        uint256 paid1
    );

    /// @notice Emitted when protocol fees are collected
    /// @param sender The address that collected
    /// @param recipient The address that received the fees
    /// @param amount0 Token0 fees collected
    /// @param amount1 Token1 fees collected
    event CollectProtocol(
        address indexed sender,
        address indexed recipient,
        uint128 amount0,
        uint128 amount1
    );

    /// @notice Emitted when a new oracle observation is written
    /// @param index The observation index
    /// @param blockTimestamp The block timestamp
    /// @param tickCumulative The tick cumulative value
    event ObservationWritten(
        uint16 indexed index,
        uint32 blockTimestamp,
        int56 tickCumulative
    );

    /// @notice Emitted when the pool is initialized
    /// @param sqrtPriceX96 The initial sqrt price
    /// @param tick The initial tick
    event Initialize(uint160 sqrtPriceX96, int24 tick);

    /// @notice Emitted when observation cardinality is increased
    /// @param observationCardinalityOld The old cardinality
    /// @param observationCardinalityNew The new cardinality
    event IncreaseObservationCardinalityNext(
        uint16 observationCardinalityOld,
        uint16 observationCardinalityNew
    );

    /// @notice Emitted when the protocol fee is set
    /// @param feeProtocolOld The old protocol fee
    /// @param feeProtocolNew The new protocol fee
    event SetFeeProtocol(uint8 feeProtocolOld, uint8 feeProtocolNew);
}
