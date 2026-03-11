// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../interfaces/IFeeEngine.sol";
import "../libraries/FullMath.sol";
import "./VolatilityTracker.sol";

/// @title FeeEngine
/// @notice Dynamic fee calculation based on market conditions
/// @dev Fee = baseFee + volatilityPremium + imbalancePremium, clamped to [minFee, maxFee].
///
///      - volatilityPremium = EMA(|price_change|) * volMultiplier
///      - imbalancePremium = (1 - imbalanceRatio)^2 * imbalanceMultiplier
///
///      Higher fees during volatile or imbalanced conditions compensate LPs for increased risk.
contract FeeEngine is IFeeEngine {
    using FullMath for uint256;

    uint256 internal constant WAD = 1e18;
    uint256 internal constant BPS_DENOMINATOR = 10000;

    /// @notice The base fee in BPS (e.g., 30 = 0.3%)
    uint24 public override baseFee;

    /// @notice The minimum fee in BPS
    uint24 public override minFee;

    /// @notice The maximum fee in BPS
    uint24 public override maxFee;

    /// @notice Multiplier for volatility premium (in BPS)
    uint256 public volMultiplier;

    /// @notice Multiplier for imbalance premium (in BPS)
    uint256 public imbalanceMultiplier;

    /// @notice The volatility tracker contract
    VolatilityTracker public immutable volatilityTracker;

    /// @notice The governance address authorized to update parameters
    address public governor;

    error FeeEngineUnauthorized();
    error FeeEngineInvalidParams();

    event FeeParametersUpdated(uint24 baseFee, uint24 minFee, uint24 maxFee, uint256 volMul, uint256 imbMul);

    modifier onlyGovernor() {
        if (msg.sender != governor) revert FeeEngineUnauthorized();
        _;
    }

    /// @notice Constructs the FeeEngine with initial parameters
    /// @param _baseFee Base fee in BPS
    /// @param _minFee Minimum fee in BPS
    /// @param _maxFee Maximum fee in BPS
    /// @param _volMultiplier Volatility multiplier
    /// @param _imbalanceMultiplier Imbalance multiplier
    /// @param _volatilityTracker Address of the VolatilityTracker
    /// @param _governor Governor address
    constructor(
        uint24 _baseFee,
        uint24 _minFee,
        uint24 _maxFee,
        uint256 _volMultiplier,
        uint256 _imbalanceMultiplier,
        address _volatilityTracker,
        address _governor
    ) {
        if (_minFee > _baseFee || _baseFee > _maxFee) revert FeeEngineInvalidParams();
        if (_maxFee > 5000) revert FeeEngineInvalidParams(); // Cap at 50%

        baseFee = _baseFee;
        minFee = _minFee;
        maxFee = _maxFee;
        volMultiplier = _volMultiplier;
        imbalanceMultiplier = _imbalanceMultiplier;
        volatilityTracker = VolatilityTracker(_volatilityTracker);
        governor = _governor;
    }

    /// @inheritdoc IFeeEngine
    function getDynamicFee(
        uint256 reserve0,
        uint256 reserve1,
        uint256 lastPrice,
        uint256 currentPrice
    ) external view override returns (uint24 feeBps) {
        uint256 totalFee = baseFee;

        // 1. Volatility premium
        uint256 volBps = volatilityTracker.getVolatility();
        uint256 volPremium = FullMath.mulDiv(volBps, volMultiplier, BPS_DENOMINATOR);
        totalFee += volPremium;

        // 2. Imbalance premium: (1 - r)^2 * imbalanceMultiplier
        if (reserve0 > 0 && reserve1 > 0) {
            uint256 minReserve = reserve0 < reserve1 ? reserve0 : reserve1;
            uint256 maxReserve = reserve0 > reserve1 ? reserve0 : reserve1;
            uint256 ratio = FullMath.mulDiv(minReserve, WAD, maxReserve);

            // imbalance = (1 - ratio)
            uint256 imbalance = WAD - ratio;
            // imbalance^2 in WAD
            uint256 imbalanceSquared = FullMath.mulDiv(imbalance, imbalance, WAD);
            // Convert to BPS and apply multiplier
            uint256 imbalancePremium = FullMath.mulDiv(
                FullMath.mulDiv(imbalanceSquared, BPS_DENOMINATOR, WAD),
                imbalanceMultiplier,
                BPS_DENOMINATOR
            );
            totalFee += imbalancePremium;
        }

        // 3. Spot price change premium (optional additional component)
        if (lastPrice > 0 && currentPrice > 0) {
            uint256 priceChange;
            if (currentPrice >= lastPrice) {
                priceChange = FullMath.mulDiv(currentPrice - lastPrice, BPS_DENOMINATOR, lastPrice);
            } else {
                priceChange = FullMath.mulDiv(lastPrice - currentPrice, BPS_DENOMINATOR, lastPrice);
            }
            // Add 10% of the instant price change as additional premium
            totalFee += priceChange / 10;
        }

        // Clamp to [minFee, maxFee]
        if (totalFee < minFee) totalFee = minFee;
        if (totalFee > maxFee) totalFee = maxFee;

        feeBps = uint24(totalFee);
    }

    /// @inheritdoc IFeeEngine
    function getVolatility() external view override returns (uint256 volBps) {
        volBps = volatilityTracker.getVolatility();
    }

    /// @inheritdoc IFeeEngine
    function updateVolatility(uint256 currentPrice) external override {
        volatilityTracker.update(currentPrice);
    }

    /// @notice Updates fee parameters (governance only)
    /// @param _baseFee New base fee
    /// @param _minFee New minimum fee
    /// @param _maxFee New maximum fee
    /// @param _volMultiplier New volatility multiplier
    /// @param _imbalanceMultiplier New imbalance multiplier
    function setFeeParameters(
        uint24 _baseFee,
        uint24 _minFee,
        uint24 _maxFee,
        uint256 _volMultiplier,
        uint256 _imbalanceMultiplier
    ) external onlyGovernor {
        if (_minFee > _baseFee || _baseFee > _maxFee) revert FeeEngineInvalidParams();
        if (_maxFee > 5000) revert FeeEngineInvalidParams();

        uint24 oldBase = baseFee;
        baseFee = _baseFee;
        minFee = _minFee;
        maxFee = _maxFee;
        volMultiplier = _volMultiplier;
        imbalanceMultiplier = _imbalanceMultiplier;

        emit FeeUpdated(oldBase, _baseFee);
        emit FeeParametersUpdated(_baseFee, _minFee, _maxFee, _volMultiplier, _imbalanceMultiplier);
    }

    /// @notice Transfers governor role
    /// @param newGovernor The new governor address
    function setGovernor(address newGovernor) external onlyGovernor {
        governor = newGovernor;
    }
}
