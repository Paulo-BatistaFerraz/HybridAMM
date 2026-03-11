// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../libraries/FullMath.sol";

/// @title VolatilityTracker
/// @notice Tracks rolling price volatility using exponential moving average (EMA)
/// @dev Records price changes on each swap and maintains an EMA of absolute price changes.
///      The EMA naturally decays old observations, effectively weighting the last ~10 swaps.
///      All values stored in a single packed storage slot for gas efficiency.
contract VolatilityTracker {
    using FullMath for uint256;

    uint256 internal constant WAD = 1e18;
    uint256 internal constant BPS = 10000;

    /// @dev EMA decay factor (0.1 in WAD = 1e17). Higher = faster response to new data
    uint256 public constant EMA_ALPHA = 1e17; // 0.1
    /// @dev Complement: 1 - alpha
    uint256 public constant EMA_ONE_MINUS_ALPHA = 9e17; // 0.9

    /// @notice Packed volatility state (fits in one 256-bit slot)
    struct VolatilityState {
        /// @dev The last recorded price (WAD)
        uint128 lastPrice;
        /// @dev The current EMA volatility (WAD)
        uint96 volatilityEma;
        /// @dev The timestamp of the last update
        uint32 lastUpdateTimestamp;
    }

    /// @notice The packed volatility state
    VolatilityState public state;

    error VolatilityTrackerZeroPrice();

    event VolatilityUpdated(uint256 newVolatility, uint256 priceChange);

    /// @notice Initializes the volatility tracker with a starting price
    /// @param initialPrice The initial price (WAD)
    function initialize(uint256 initialPrice) external {
        if (initialPrice == 0) revert VolatilityTrackerZeroPrice();
        state = VolatilityState({
            lastPrice: uint128(initialPrice),
            volatilityEma: 0,
            lastUpdateTimestamp: uint32(block.timestamp)
        });
    }

    /// @notice Updates the volatility tracker with a new price observation
    /// @param currentPrice The new price (WAD)
    function update(uint256 currentPrice) external {
        if (currentPrice == 0) revert VolatilityTrackerZeroPrice();

        VolatilityState memory s = state;

        if (s.lastPrice == 0) {
            // First observation
            state.lastPrice = uint128(currentPrice);
            state.lastUpdateTimestamp = uint32(block.timestamp);
            return;
        }

        // Calculate absolute percentage price change
        uint256 priceChange;
        if (currentPrice >= s.lastPrice) {
            priceChange = FullMath.mulDiv(currentPrice - s.lastPrice, WAD, s.lastPrice);
        } else {
            priceChange = FullMath.mulDiv(s.lastPrice - currentPrice, WAD, s.lastPrice);
        }

        // Update EMA: vol = alpha * |priceChange| + (1 - alpha) * prevVol
        uint256 newVol = FullMath.mulDiv(EMA_ALPHA, priceChange, WAD)
            + FullMath.mulDiv(EMA_ONE_MINUS_ALPHA, uint256(s.volatilityEma), WAD);

        // Time decay: if significant time has passed, decay the volatility
        uint256 timeDelta = block.timestamp - s.lastUpdateTimestamp;
        if (timeDelta > 3600) {
            // Decay by 50% per hour of inactivity
            uint256 hoursPassed = timeDelta / 3600;
            for (uint256 i = 0; i < hoursPassed && i < 10; i++) {
                newVol = newVol / 2;
            }
        }

        // Cap at uint96 max
        if (newVol > type(uint96).max) newVol = type(uint96).max;

        state = VolatilityState({
            lastPrice: uint128(currentPrice),
            volatilityEma: uint96(newVol),
            lastUpdateTimestamp: uint32(block.timestamp)
        });

        emit VolatilityUpdated(newVol, priceChange);
    }

    /// @notice Returns the current estimated volatility in BPS
    /// @return volBps The volatility in basis points
    function getVolatility() external view returns (uint256 volBps) {
        // Convert from WAD to BPS: vol_bps = vol_wad * 10000 / 1e18
        volBps = FullMath.mulDiv(uint256(state.volatilityEma), BPS, WAD);
    }

    /// @notice Returns the current EMA volatility in WAD
    /// @return volatility The volatility in WAD
    function getVolatilityWad() external view returns (uint256 volatility) {
        volatility = uint256(state.volatilityEma);
    }

    /// @notice Returns the last recorded price
    /// @return price The last price in WAD
    function getLastPrice() external view returns (uint256 price) {
        price = uint256(state.lastPrice);
    }
}
