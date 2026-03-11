// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../interfaces/IHybridPool.sol";
import "../interfaces/ISwapCallback.sol";
import "../libraries/FullMath.sol";
import "../libraries/SafeCastLib.sol";
import "../libraries/TransferHelper.sol";
import "../libraries/LiquidityMath.sol";
import "../libraries/SqrtPriceMath.sol";
import "../libraries/TickBitmap.sol";
import "../curve/TickMath.sol";
import "../curve/SwapMath.sol";
import "../curve/SigmoidBlend.sol";
import "../curve/InvariantCalculator.sol";
import "./PoolState.sol";
import "./PoolImmutables.sol";
import "./PoolEvents.sol";
import "./FlashLoan.sol";

/// @title HybridPool
/// @notice Main pool contract for the hybrid AMM — swap, flash, mint, burn, collect, observe
/// @dev Combines concentrated liquidity with the hybrid constant-sum/product curve.
///      Uses a callback pattern for token transfers (tokens transferred before callback,
///      caller must ensure tokens arrive). This prevents reentrancy issues and enables flash swaps.
contract HybridPool is IHybridPool, PoolState, PoolImmutables, PoolEvents, FlashLoan {
    using SafeCastLib for uint256;
    using SafeCastLib for int256;
    using TickBitmap for mapping(int16 => uint256);
    using LiquidityMath for uint128;

    uint256 internal constant WAD = 1e18;
    uint256 internal constant Q128 = 1 << 128;
    uint256 internal constant FEE_DENOM = 1_000_000;

    error PoolNotInitialized();
    error PoolAlreadyInitialized();
    error PoolLocked();
    error PoolInvalidTickRange();
    error PoolInvalidAmount();
    error PoolInsufficientOutput();
    error PoolPriceLimitInvalid();
    error PoolTickSpacingMismatch();
    error PoolMaxLiquidityExceeded();
    error PoolUnauthorized();

    /// @notice Observation array for TWAP oracle
    struct Observation {
        uint32 blockTimestamp;
        int56 tickCumulative;
        uint160 secondsPerLiquidityCumulativeX128;
        bool initialized;
    }

    /// @notice Oracle observations ring buffer
    Observation[65535] public observations;

    /// @dev Reentrancy lock modifier
    modifier lock() {
        if (!slot0.unlocked) revert PoolLocked();
        slot0.unlocked = false;
        _;
        slot0.unlocked = true;
    }

    /// @notice Creates a new HybridPool
    constructor(
        address _factory,
        address _token0,
        address _token1,
        uint24 _fee,
        int24 _tickSpacing,
        uint256 _curveAlpha,
        uint256 _curveThreshold
    ) PoolImmutables(_factory, _token0, _token1, _fee, _tickSpacing, _curveAlpha, _curveThreshold) {
        // Pool starts locked, must be initialized first
    }

    /// @inheritdoc IHybridPool
    function initialize(uint160 sqrtPriceX96) external override {
        if (slot0.sqrtPriceX96 != 0) revert PoolAlreadyInitialized();

        int24 tick = TickMath.getTickAtSqrtRatio(sqrtPriceX96);

        // Initialize the first observation
        observations[0] = Observation({
            blockTimestamp: uint32(block.timestamp),
            tickCumulative: 0,
            secondsPerLiquidityCumulativeX128: 0,
            initialized: true
        });

        slot0 = Slot0({
            sqrtPriceX96: sqrtPriceX96,
            tick: tick,
            observationIndex: 0,
            observationCardinality: 1,
            observationCardinalityNext: 1,
            feeProtocol: 0,
            unlocked: true
        });

        emit Initialize(sqrtPriceX96, tick);
    }

    /// @inheritdoc IHybridPool
    function swap(
        address recipient,
        bool zeroForOne,
        int256 amountSpecified,
        uint160 sqrtPriceLimitX96,
        bytes calldata data
    ) external override lock returns (int256 amount0, int256 amount1) {
        if (amountSpecified == 0) revert PoolInvalidAmount();

        Slot0 memory slot0Start = slot0;
        if (slot0Start.sqrtPriceX96 == 0) revert PoolNotInitialized();

        // Validate price limit
        if (zeroForOne) {
            if (sqrtPriceLimitX96 >= slot0Start.sqrtPriceX96 || sqrtPriceLimitX96 <= TickMath.MIN_SQRT_RATIO) {
                revert PoolPriceLimitInvalid();
            }
        } else {
            if (sqrtPriceLimitX96 <= slot0Start.sqrtPriceX96 || sqrtPriceLimitX96 >= TickMath.MAX_SQRT_RATIO) {
                revert PoolPriceLimitInvalid();
            }
        }

        bool exactInput = amountSpecified > 0;

        // Swap state
        uint160 sqrtPriceX96Current = slot0Start.sqrtPriceX96;
        int24 tickCurrent = slot0Start.tick;
        uint128 liquidityCurrent = liquidity;
        uint256 feeGrowthGlobalX128 = zeroForOne ? feeGrowthGlobal0X128 : feeGrowthGlobal1X128;
        int256 amountRemaining = amountSpecified;
        int256 amountCalc = 0;
        uint128 protocolFeeAccum = 0;

        // Swap loop — step through tick ranges
        while (amountRemaining != 0 && sqrtPriceX96Current != sqrtPriceLimitX96) {
            // Find next initialized tick
            (int24 tickNext, bool initialized) = tickBitmap.nextInitializedTickWithinOneWord(
                tickCurrent, tickSpacing, zeroForOne
            );

            // Clamp tick
            if (tickNext < TickMath.MIN_TICK) tickNext = TickMath.MIN_TICK;
            else if (tickNext > TickMath.MAX_TICK) tickNext = TickMath.MAX_TICK;

            uint160 sqrtPriceNextX96 = TickMath.getSqrtRatioAtTick(tickNext);

            // Target price (clamped by limit)
            uint160 sqrtRatioTargetX96;
            if (zeroForOne) {
                sqrtRatioTargetX96 = sqrtPriceNextX96 < sqrtPriceLimitX96
                    ? sqrtPriceLimitX96 : sqrtPriceNextX96;
            } else {
                sqrtRatioTargetX96 = sqrtPriceNextX96 > sqrtPriceLimitX96
                    ? sqrtPriceLimitX96 : sqrtPriceNextX96;
            }

            // Compute step
            uint256 stepAmountIn;
            uint256 stepAmountOut;
            uint256 stepFeeAmount;
            uint160 sqrtPriceUpdated;

            (sqrtPriceUpdated, stepAmountIn, stepAmountOut, stepFeeAmount) = _computeStep(
                sqrtPriceX96Current,
                sqrtRatioTargetX96,
                liquidityCurrent,
                amountRemaining,
                exactInput
            );

            sqrtPriceX96Current = sqrtPriceUpdated;

            // Update remaining and calculated amounts
            if (exactInput) {
                amountRemaining -= int256(stepAmountIn + stepFeeAmount);
                amountCalc -= int256(stepAmountOut);
            } else {
                amountRemaining += int256(stepAmountOut);
                amountCalc += int256(stepAmountIn + stepFeeAmount);
            }

            // Accumulate fees
            if (liquidityCurrent > 0) {
                uint256 feeForLPs = stepFeeAmount;
                if (slot0Start.feeProtocol > 0) {
                    uint256 protocolPortion = stepFeeAmount * slot0Start.feeProtocol / 100;
                    feeForLPs -= protocolPortion;
                    protocolFeeAccum += uint128(protocolPortion);
                }
                feeGrowthGlobalX128 += FullMath.mulDiv(feeForLPs, Q128, liquidityCurrent);
            }

            // Cross tick if needed
            if (sqrtPriceX96Current == sqrtPriceNextX96) {
                if (initialized) {
                    TickInfo storage tickInfo = ticks[tickNext];

                    // Update outside fee growth on cross
                    if (!zeroForOne) {
                        tickInfo.feeGrowthOutside0X128 = feeGrowthGlobal0X128 - tickInfo.feeGrowthOutside0X128;
                        tickInfo.feeGrowthOutside1X128 = feeGrowthGlobal1X128 - tickInfo.feeGrowthOutside1X128;
                    }

                    int128 liquidityNet = tickInfo.liquidityNet;
                    if (zeroForOne) liquidityNet = -liquidityNet;
                    liquidityCurrent = LiquidityMath.addDelta(liquidityCurrent, liquidityNet);
                }
                tickCurrent = zeroForOne ? tickNext - 1 : tickNext;
            } else if (sqrtPriceX96Current != slot0Start.sqrtPriceX96) {
                tickCurrent = TickMath.getTickAtSqrtRatio(sqrtPriceX96Current);
            }
        }

        // Update state
        slot0.sqrtPriceX96 = sqrtPriceX96Current;
        slot0.tick = tickCurrent;

        if (liquidityCurrent != liquidity) {
            liquidity = liquidityCurrent;
        }

        // Update fee growth global
        if (zeroForOne) {
            feeGrowthGlobal0X128 = feeGrowthGlobalX128;
            if (protocolFeeAccum > 0) protocolFees0 += protocolFeeAccum;
        } else {
            feeGrowthGlobal1X128 = feeGrowthGlobalX128;
            if (protocolFeeAccum > 0) protocolFees1 += protocolFeeAccum;
        }

        // Determine final amounts
        if (zeroForOne == exactInput) {
            amount0 = amountSpecified - amountRemaining;
            amount1 = amountCalc;
        } else {
            amount0 = amountCalc;
            amount1 = amountSpecified - amountRemaining;
        }

        // Transfer tokens
        if (zeroForOne) {
            if (amount1 < 0) {
                TransferHelper.safeTransfer(token1, recipient, uint256(-amount1));
            }
            // Callback for payment
            uint256 balance0Before = TransferHelper.getBalance(token0);
            ISwapCallback(msg.sender).swapCallback(amount0, amount1, data);
            if (TransferHelper.getBalance(token0) < balance0Before + uint256(amount0)) {
                revert PoolInsufficientOutput();
            }
        } else {
            if (amount0 < 0) {
                TransferHelper.safeTransfer(token0, recipient, uint256(-amount0));
            }
            uint256 balance1Before = TransferHelper.getBalance(token1);
            ISwapCallback(msg.sender).swapCallback(amount0, amount1, data);
            if (TransferHelper.getBalance(token1) < balance1Before + uint256(amount1)) {
                revert PoolInsufficientOutput();
            }
        }

        // Update reserves
        _updateReserves(amount0, amount1);

        // Write oracle observation
        _writeObservation(tickCurrent, liquidityCurrent);

        emit Swap(msg.sender, recipient, amount0, amount1, sqrtPriceX96Current, liquidityCurrent, tickCurrent);
    }

    /// @inheritdoc IHybridPool
    function mint(
        address recipient,
        int24 tickLower,
        int24 tickUpper,
        uint128 amount,
        bytes calldata data
    ) external override lock returns (uint256 amount0, uint256 amount1) {
        if (amount == 0) revert PoolInvalidAmount();
        if (tickLower >= tickUpper) revert PoolInvalidTickRange();
        if (tickLower % tickSpacing != 0 || tickUpper % tickSpacing != 0) revert PoolTickSpacingMismatch();

        // Update position
        PositionInfo storage position = _updatePosition(
            recipient, tickLower, tickUpper, int128(amount)
        );

        // Calculate token amounts needed
        int24 tickCurrent = slot0.tick;
        uint160 sqrtPriceX96Current = slot0.sqrtPriceX96;

        if (tickCurrent < tickLower) {
            // Current price below range: only token0
            amount0 = SqrtPriceMath.getAmount0Delta(
                TickMath.getSqrtRatioAtTick(tickLower),
                TickMath.getSqrtRatioAtTick(tickUpper),
                amount,
                true
            );
        } else if (tickCurrent < tickUpper) {
            // Current price within range: both tokens
            amount0 = SqrtPriceMath.getAmount0Delta(
                sqrtPriceX96Current,
                TickMath.getSqrtRatioAtTick(tickUpper),
                amount,
                true
            );
            amount1 = SqrtPriceMath.getAmount1Delta(
                TickMath.getSqrtRatioAtTick(tickLower),
                sqrtPriceX96Current,
                amount,
                true
            );
            // Update active liquidity
            liquidity = liquidity.addLiquidity(amount);
        } else {
            // Current price above range: only token1
            amount1 = SqrtPriceMath.getAmount1Delta(
                TickMath.getSqrtRatioAtTick(tickLower),
                TickMath.getSqrtRatioAtTick(tickUpper),
                amount,
                true
            );
        }

        // Update tick state
        _updateTick(tickLower, int128(amount), tickCurrent, true);
        _updateTick(tickUpper, int128(amount), tickCurrent, false);

        // Callback — caller must transfer tokens
        uint256 balance0Before = TransferHelper.getBalance(token0);
        uint256 balance1Before = TransferHelper.getBalance(token1);

        IMintCallback(msg.sender).mintCallback(amount0, amount1, data);

        if (amount0 > 0 && TransferHelper.getBalance(token0) < balance0Before + amount0) {
            revert PoolInsufficientOutput();
        }
        if (amount1 > 0 && TransferHelper.getBalance(token1) < balance1Before + amount1) {
            revert PoolInsufficientOutput();
        }

        // Update reserves
        reserve0 += amount0;
        reserve1 += amount1;

        emit Mint(msg.sender, recipient, tickLower, tickUpper, amount, amount0, amount1);
    }

    /// @inheritdoc IHybridPool
    function burn(
        int24 tickLower,
        int24 tickUpper,
        uint128 amount
    ) external override lock returns (uint256 amount0, uint256 amount1) {
        // Update position (negative delta)
        PositionInfo storage position = _updatePosition(
            msg.sender, tickLower, tickUpper, -int128(amount)
        );

        int24 tickCurrent = slot0.tick;
        uint160 sqrtPriceX96Current = slot0.sqrtPriceX96;

        if (tickCurrent < tickLower) {
            amount0 = SqrtPriceMath.getAmount0Delta(
                TickMath.getSqrtRatioAtTick(tickLower),
                TickMath.getSqrtRatioAtTick(tickUpper),
                amount,
                false
            );
        } else if (tickCurrent < tickUpper) {
            amount0 = SqrtPriceMath.getAmount0Delta(
                sqrtPriceX96Current,
                TickMath.getSqrtRatioAtTick(tickUpper),
                amount,
                false
            );
            amount1 = SqrtPriceMath.getAmount1Delta(
                TickMath.getSqrtRatioAtTick(tickLower),
                sqrtPriceX96Current,
                amount,
                false
            );
            liquidity = liquidity.subLiquidity(amount);
        } else {
            amount1 = SqrtPriceMath.getAmount1Delta(
                TickMath.getSqrtRatioAtTick(tickLower),
                TickMath.getSqrtRatioAtTick(tickUpper),
                amount,
                false
            );
        }

        // Add to tokens owed
        if (amount0 > 0 || amount1 > 0) {
            position.tokensOwed0 += uint128(amount0);
            position.tokensOwed1 += uint128(amount1);
        }

        // Update tick state
        _updateTick(tickLower, -int128(amount), tickCurrent, true);
        _updateTick(tickUpper, -int128(amount), tickCurrent, false);

        emit Burn(msg.sender, tickLower, tickUpper, amount, amount0, amount1);
    }

    /// @inheritdoc IHybridPool
    function collect(
        address recipient,
        int24 tickLower,
        int24 tickUpper,
        uint128 amount0Requested,
        uint128 amount1Requested
    ) external override lock returns (uint128 amount0, uint128 amount1) {
        bytes32 key = _positionKey(msg.sender, tickLower, tickUpper);
        PositionInfo storage position = positions[key];

        amount0 = amount0Requested > position.tokensOwed0 ? position.tokensOwed0 : amount0Requested;
        amount1 = amount1Requested > position.tokensOwed1 ? position.tokensOwed1 : amount1Requested;

        if (amount0 > 0) {
            position.tokensOwed0 -= amount0;
            TransferHelper.safeTransfer(token0, recipient, amount0);
            reserve0 -= amount0;
        }
        if (amount1 > 0) {
            position.tokensOwed1 -= amount1;
            TransferHelper.safeTransfer(token1, recipient, amount1);
            reserve1 -= amount1;
        }

        emit Collect(msg.sender, recipient, tickLower, tickUpper, amount0, amount1);
    }

    /// @inheritdoc IHybridPool
    function flash(
        address recipient,
        uint256 amount0,
        uint256 amount1,
        bytes calldata data
    ) external override lock {
        _executeFlash(recipient, amount0, amount1, data, token0, token1, fee);
    }

    /// @inheritdoc IHybridPool
    function observe(uint32[] calldata secondsAgos)
        external
        view
        override
        returns (int56[] memory tickCumulatives, uint160[] memory secondsPerLiquidityCumulativeX128s)
    {
        uint16 cardinalityNow = slot0.observationCardinality;
        uint16 indexNow = slot0.observationIndex;
        int24 tickNow = slot0.tick;
        uint128 liquidityNow = liquidity;

        tickCumulatives = new int56[](secondsAgos.length);
        secondsPerLiquidityCumulativeX128s = new uint160[](secondsAgos.length);

        for (uint256 i = 0; i < secondsAgos.length; i++) {
            (tickCumulatives[i], secondsPerLiquidityCumulativeX128s[i]) = _observeSingle(
                uint32(block.timestamp),
                secondsAgos[i],
                tickNow,
                indexNow,
                liquidityNow,
                cardinalityNow
            );
        }
    }

    /// @inheritdoc IHybridPool
    function increaseObservationCardinalityNext(uint16 observationCardinalityNext) external override {
        uint16 current = slot0.observationCardinalityNext;
        if (observationCardinalityNext <= current) return;

        // Initialize new observation slots
        for (uint16 i = current; i < observationCardinalityNext; i++) {
            observations[i].blockTimestamp = 1; // Mark as growable
        }

        slot0.observationCardinalityNext = observationCardinalityNext;
        emit IncreaseObservationCardinalityNext(current, observationCardinalityNext);
    }

    /// @notice Collects accumulated protocol fees
    /// @param recipient The address to receive the fees
    /// @param amount0Requested Max token0 to collect
    /// @param amount1Requested Max token1 to collect
    /// @return amount0 Collected token0 amount
    /// @return amount1 Collected token1 amount
    function collectProtocol(
        address recipient,
        uint128 amount0Requested,
        uint128 amount1Requested
    ) external returns (uint128 amount0, uint128 amount1) {
        if (msg.sender != factory) revert PoolUnauthorized();

        amount0 = amount0Requested > protocolFees0 ? protocolFees0 : amount0Requested;
        amount1 = amount1Requested > protocolFees1 ? protocolFees1 : amount1Requested;

        if (amount0 > 0) {
            protocolFees0 -= amount0;
            TransferHelper.safeTransfer(token0, recipient, amount0);
        }
        if (amount1 > 0) {
            protocolFees1 -= amount1;
            TransferHelper.safeTransfer(token1, recipient, amount1);
        }

        emit CollectProtocol(msg.sender, recipient, amount0, amount1);
    }

    /// @notice Sets the protocol fee percentage
    /// @param feeProtocol The protocol fee (0-50)
    function setFeeProtocol(uint8 feeProtocol) external {
        if (msg.sender != factory) revert PoolUnauthorized();
        if (feeProtocol > 50) revert PoolInvalidAmount();

        uint8 old = slot0.feeProtocol;
        slot0.feeProtocol = feeProtocol;
        emit SetFeeProtocol(old, feeProtocol);
    }

    // ============ Internal Functions ============

    /// @dev Computes a single swap step
    function _computeStep(
        uint160 sqrtPriceCurrent,
        uint160 sqrtPriceTarget,
        uint128 liq,
        int256 amountRemaining,
        bool exactInput
    ) internal view returns (
        uint160 sqrtPriceNext,
        uint256 amountIn,
        uint256 amountOut,
        uint256 feeAmount
    ) {
        bool zeroForOne = sqrtPriceCurrent >= sqrtPriceTarget;

        if (exactInput) {
            uint256 amountRemainingAbs = uint256(amountRemaining);
            uint256 amountRemainingLessFee = amountRemainingAbs
                - FullMath.mulDiv(amountRemainingAbs, fee, FEE_DENOM);

            amountIn = zeroForOne
                ? SqrtPriceMath.getAmount0Delta(sqrtPriceTarget, sqrtPriceCurrent, liq, true)
                : SqrtPriceMath.getAmount1Delta(sqrtPriceCurrent, sqrtPriceTarget, liq, true);

            if (amountRemainingLessFee >= amountIn) {
                sqrtPriceNext = sqrtPriceTarget;
            } else {
                sqrtPriceNext = SqrtPriceMath.getNextSqrtPriceFromInput(
                    sqrtPriceCurrent, liq, amountRemainingLessFee, zeroForOne
                );
            }

            bool max = sqrtPriceNext == sqrtPriceTarget;

            if (zeroForOne) {
                if (!max) amountIn = SqrtPriceMath.getAmount0Delta(sqrtPriceNext, sqrtPriceCurrent, liq, true);
                amountOut = SqrtPriceMath.getAmount1Delta(sqrtPriceNext, sqrtPriceCurrent, liq, false);
            } else {
                if (!max) amountIn = SqrtPriceMath.getAmount1Delta(sqrtPriceCurrent, sqrtPriceNext, liq, true);
                amountOut = SqrtPriceMath.getAmount0Delta(sqrtPriceCurrent, sqrtPriceNext, liq, false);
            }

            if (!max) {
                feeAmount = amountRemainingAbs - amountIn;
            } else {
                feeAmount = FullMath.mulDivRoundingUp(amountIn, fee, FEE_DENOM - fee);
            }
        } else {
            uint256 amountRemainingAbs = uint256(-amountRemaining);

            amountOut = zeroForOne
                ? SqrtPriceMath.getAmount1Delta(sqrtPriceTarget, sqrtPriceCurrent, liq, false)
                : SqrtPriceMath.getAmount0Delta(sqrtPriceCurrent, sqrtPriceTarget, liq, false);

            if (amountRemainingAbs >= amountOut) {
                sqrtPriceNext = sqrtPriceTarget;
            } else {
                sqrtPriceNext = SqrtPriceMath.getNextSqrtPriceFromOutput(
                    sqrtPriceCurrent, liq, amountRemainingAbs, zeroForOne
                );
            }

            bool max = sqrtPriceNext == sqrtPriceTarget;

            if (zeroForOne) {
                amountIn = SqrtPriceMath.getAmount0Delta(sqrtPriceNext, sqrtPriceCurrent, liq, true);
                if (!max) amountOut = SqrtPriceMath.getAmount1Delta(sqrtPriceNext, sqrtPriceCurrent, liq, false);
            } else {
                amountIn = SqrtPriceMath.getAmount1Delta(sqrtPriceCurrent, sqrtPriceNext, liq, true);
                if (!max) amountOut = SqrtPriceMath.getAmount0Delta(sqrtPriceCurrent, sqrtPriceNext, liq, false);
            }

            feeAmount = FullMath.mulDivRoundingUp(amountIn, fee, FEE_DENOM - fee);
        }
    }

    /// @dev Updates tick info for liquidity changes
    function _updateTick(
        int24 tick,
        int128 liquidityDelta,
        int24 tickCurrent,
        bool isLower
    ) internal {
        TickInfo storage info = ticks[tick];
        uint128 liquidityGrossBefore = info.liquidityGross;
        uint128 liquidityGrossAfter = LiquidityMath.addDelta(liquidityGrossBefore, liquidityDelta);

        if (liquidityGrossAfter > maxLiquidityPerTick) revert PoolMaxLiquidityExceeded();

        bool flipped = (liquidityGrossAfter == 0) != (liquidityGrossBefore == 0);

        if (liquidityGrossBefore == 0) {
            // Initialize tick
            if (tick <= tickCurrent) {
                info.feeGrowthOutside0X128 = feeGrowthGlobal0X128;
                info.feeGrowthOutside1X128 = feeGrowthGlobal1X128;
            }
            info.initialized = true;
        }

        info.liquidityGross = liquidityGrossAfter;
        info.liquidityNet = isLower
            ? info.liquidityNet + liquidityDelta
            : info.liquidityNet - liquidityDelta;

        if (flipped) {
            tickBitmap.flipTick(tick, tickSpacing);
        }
    }

    /// @dev Writes an oracle observation
    function _writeObservation(int24 tick, uint128 liq) internal {
        Observation memory last = observations[slot0.observationIndex];

        if (last.blockTimestamp == uint32(block.timestamp)) return; // Only one observation per block

        uint16 indexUpdated = (slot0.observationIndex + 1) % slot0.observationCardinalityNext;
        uint16 cardinalityUpdated = slot0.observationCardinality;

        if (indexUpdated >= cardinalityUpdated) {
            if (slot0.observationCardinalityNext > cardinalityUpdated) {
                cardinalityUpdated = slot0.observationCardinalityNext;
            }
        }

        uint32 delta = uint32(block.timestamp) - last.blockTimestamp;

        observations[indexUpdated] = Observation({
            blockTimestamp: uint32(block.timestamp),
            tickCumulative: last.tickCumulative + int56(tick) * int56(int32(delta)),
            secondsPerLiquidityCumulativeX128: last.secondsPerLiquidityCumulativeX128
                + (liq > 0 ? uint160((uint256(delta) << 128) / liq) : 0),
            initialized: true
        });

        slot0.observationIndex = indexUpdated;
        if (cardinalityUpdated != slot0.observationCardinality) {
            slot0.observationCardinality = cardinalityUpdated;
        }

        emit ObservationWritten(indexUpdated, uint32(block.timestamp), observations[indexUpdated].tickCumulative);
    }

    /// @dev Returns a single observation at a given time ago
    function _observeSingle(
        uint32 time,
        uint32 secondsAgo,
        int24 tick,
        uint16 index,
        uint128 liq,
        uint16 cardinality
    ) internal view returns (int56 tickCumulative, uint160 secondsPerLiquidityCumulativeX128) {
        if (secondsAgo == 0) {
            Observation memory last = observations[index];
            if (last.blockTimestamp != time) {
                uint32 delta = time - last.blockTimestamp;
                tickCumulative = last.tickCumulative + int56(tick) * int56(int32(delta));
                secondsPerLiquidityCumulativeX128 = last.secondsPerLiquidityCumulativeX128
                    + (liq > 0 ? uint160((uint256(delta) << 128) / liq) : 0);
            } else {
                tickCumulative = last.tickCumulative;
                secondsPerLiquidityCumulativeX128 = last.secondsPerLiquidityCumulativeX128;
            }
            return (tickCumulative, secondsPerLiquidityCumulativeX128);
        }

        uint32 target = time - secondsAgo;

        // Binary search through observations
        (Observation memory beforeOrAt, Observation memory atOrAfter) = _getSurroundingObservations(
            target, tick, index, liq, cardinality
        );

        if (target == beforeOrAt.blockTimestamp) {
            return (beforeOrAt.tickCumulative, beforeOrAt.secondsPerLiquidityCumulativeX128);
        } else if (target == atOrAfter.blockTimestamp) {
            return (atOrAfter.tickCumulative, atOrAfter.secondsPerLiquidityCumulativeX128);
        } else {
            // Interpolate
            uint32 observationTimeDelta = atOrAfter.blockTimestamp - beforeOrAt.blockTimestamp;
            uint32 targetDelta = target - beforeOrAt.blockTimestamp;

            tickCumulative = beforeOrAt.tickCumulative
                + ((atOrAfter.tickCumulative - beforeOrAt.tickCumulative) / int56(int32(observationTimeDelta)))
                    * int56(int32(targetDelta));

            secondsPerLiquidityCumulativeX128 = beforeOrAt.secondsPerLiquidityCumulativeX128
                + uint160(
                    (uint256(atOrAfter.secondsPerLiquidityCumulativeX128 - beforeOrAt.secondsPerLiquidityCumulativeX128)
                        * targetDelta) / observationTimeDelta
                );
        }
    }

    /// @dev Binary search for surrounding observations
    function _getSurroundingObservations(
        uint32 target,
        int24 tick,
        uint16 index,
        uint128 liq,
        uint16 cardinality
    ) internal view returns (Observation memory beforeOrAt, Observation memory atOrAfter) {
        // Start with most recent observation
        beforeOrAt = observations[index];

        if (beforeOrAt.blockTimestamp <= target) {
            if (beforeOrAt.blockTimestamp == target) {
                return (beforeOrAt, beforeOrAt);
            }
            // Target is at or after most recent observation
            uint32 delta = target - beforeOrAt.blockTimestamp;
            atOrAfter = Observation({
                blockTimestamp: target,
                tickCumulative: beforeOrAt.tickCumulative + int56(tick) * int56(int32(delta)),
                secondsPerLiquidityCumulativeX128: beforeOrAt.secondsPerLiquidityCumulativeX128
                    + (liq > 0 ? uint160((uint256(delta) << 128) / liq) : 0),
                initialized: true
            });
            return (beforeOrAt, atOrAfter);
        }

        // Binary search
        uint256 l = (index + 1) % cardinality;
        uint256 r = l + cardinality - 1;

        while (l < r) {
            uint256 mid = (l + r) / 2;
            Observation memory midObs = observations[mid % cardinality];

            if (!midObs.initialized) {
                l = mid + 1;
                continue;
            }

            if (midObs.blockTimestamp <= target) {
                beforeOrAt = midObs;
                l = mid + 1;
            } else {
                atOrAfter = midObs;
                r = mid;
            }
        }
    }
}
