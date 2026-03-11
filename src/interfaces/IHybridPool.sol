// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title IHybridPool
/// @notice Interface for the hybrid AMM pool — swap, flash, observe, liquidity operations
interface IHybridPool {
    /// @notice Packed pool state in a single storage slot
    /// @return sqrtPriceX96 The current sqrt price as Q64.96
    /// @return tick The current tick
    /// @return observationIndex The index of the last oracle observation written
    /// @return observationCardinality The current max number of observations stored
    /// @return observationCardinalityNext The next max number of observations
    /// @return feeProtocol The protocol fee (as percentage of LP fee, 0-50)
    /// @return unlocked Whether the pool is currently unlocked (reentrancy guard)
    function slot0()
        external
        view
        returns (
            uint160 sqrtPriceX96,
            int24 tick,
            uint16 observationIndex,
            uint16 observationCardinality,
            uint16 observationCardinalityNext,
            uint8 feeProtocol,
            bool unlocked
        );

    /// @notice The pool's token0
    function token0() external view returns (address);

    /// @notice The pool's token1
    function token1() external view returns (address);

    /// @notice The pool's fee in hundredths of a bip (1 = 0.0001%)
    function fee() external view returns (uint24);

    /// @notice The pool tick spacing
    function tickSpacing() external view returns (int24);

    /// @notice The maximum amount of liquidity per tick
    function maxLiquidityPerTick() external view returns (uint128);

    /// @notice Current active liquidity in the pool
    function liquidity() external view returns (uint128);

    /// @notice Swap token0 for token1, or token1 for token0
    /// @param recipient The address to receive the output tokens
    /// @param zeroForOne The direction of the swap (true = token0 -> token1)
    /// @param amountSpecified The amount of the swap (positive = exact input, negative = exact output)
    /// @param sqrtPriceLimitX96 The sqrt price limit (stops swap if crossed)
    /// @param data Any data to be passed through to the callback
    /// @return amount0 The delta of token0 (negative = sent, positive = received)
    /// @return amount1 The delta of token1 (negative = sent, positive = received)
    function swap(
        address recipient,
        bool zeroForOne,
        int256 amountSpecified,
        uint160 sqrtPriceLimitX96,
        bytes calldata data
    ) external returns (int256 amount0, int256 amount1);

    /// @notice Receive token0 and/or token1 and pay it back + fee in the callback
    /// @param recipient The address to receive the flash loan
    /// @param amount0 The amount of token0 to flash
    /// @param amount1 The amount of token1 to flash
    /// @param data Any data to be passed through to the callback
    function flash(
        address recipient,
        uint256 amount0,
        uint256 amount1,
        bytes calldata data
    ) external;

    /// @notice Returns cumulative tick and liquidity values for TWAP calculations
    /// @param secondsAgos Array of seconds ago from which to return observations
    /// @return tickCumulatives Cumulative tick values at each secondsAgo
    /// @return secondsPerLiquidityCumulativeX128s Cumulative seconds per liquidity at each secondsAgo
    function observe(uint32[] calldata secondsAgos)
        external
        view
        returns (int56[] memory tickCumulatives, uint160[] memory secondsPerLiquidityCumulativeX128s);

    /// @notice Add liquidity to a concentrated position
    /// @param recipient The owner of the position
    /// @param tickLower The lower tick of the position
    /// @param tickUpper The upper tick of the position
    /// @param amount The amount of liquidity to add
    /// @param data Any data passed to the callback
    /// @return amount0 The amount of token0 deposited
    /// @return amount1 The amount of token1 deposited
    function mint(
        address recipient,
        int24 tickLower,
        int24 tickUpper,
        uint128 amount,
        bytes calldata data
    ) external returns (uint256 amount0, uint256 amount1);

    /// @notice Remove liquidity from a concentrated position
    /// @param tickLower The lower tick of the position
    /// @param tickUpper The upper tick of the position
    /// @param amount The amount of liquidity to remove
    /// @return amount0 The amount of token0 owed
    /// @return amount1 The amount of token1 owed
    function burn(
        int24 tickLower,
        int24 tickUpper,
        uint128 amount
    ) external returns (uint256 amount0, uint256 amount1);

    /// @notice Collect tokens owed to a position
    /// @param recipient The address to receive the tokens
    /// @param tickLower The lower tick of the position
    /// @param tickUpper The upper tick of the position
    /// @param amount0Requested The max amount of token0 to collect
    /// @param amount1Requested The max amount of token1 to collect
    /// @return amount0 The amount of token0 collected
    /// @return amount1 The amount of token1 collected
    function collect(
        address recipient,
        int24 tickLower,
        int24 tickUpper,
        uint128 amount0Requested,
        uint128 amount1Requested
    ) external returns (uint128 amount0, uint128 amount1);

    /// @notice Increase the observation cardinality
    /// @param observationCardinalityNext The desired minimum cardinality
    function increaseObservationCardinalityNext(uint16 observationCardinalityNext) external;

    /// @notice Initialize the pool with a starting sqrt price
    /// @param sqrtPriceX96 The initial sqrt price (Q64.96)
    function initialize(uint160 sqrtPriceX96) external;
}
