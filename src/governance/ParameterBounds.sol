// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title ParameterBounds
/// @notice Hardcoded bounds on all tunable parameters that governance CANNOT exceed
/// @dev These are safety rails — even a compromised governor cannot set parameters
///      outside these bounds. This protects users from governance attacks.
library ParameterBounds {
    // ============ Curve Parameters ============
    uint256 internal constant MIN_ALPHA = 1e18;       // alpha >= 1
    uint256 internal constant MAX_ALPHA = 50e18;      // alpha <= 50
    uint256 internal constant MIN_THRESHOLD = 5e17;   // threshold >= 0.5
    uint256 internal constant MAX_THRESHOLD = 99e16;  // threshold <= 0.99

    // ============ Fee Parameters ============
    uint24 internal constant MIN_FEE = 1;             // >= 0.0001%
    uint24 internal constant MAX_FEE = 50000;         // <= 5%
    uint24 internal constant MIN_BASE_FEE = 1;        // >= 0.0001%
    uint24 internal constant MAX_BASE_FEE = 10000;    // <= 1%

    // ============ Protocol Fee ============
    uint8 internal constant MAX_PROTOCOL_FEE = 50;    // <= 50% of LP fee

    // ============ Multipliers ============
    uint256 internal constant MAX_VOL_MULTIPLIER = 100;
    uint256 internal constant MAX_IMBALANCE_MULTIPLIER = 200;

    // ============ Governance Timing ============
    uint256 internal constant MIN_TIMELOCK_DELAY = 24 hours;
    uint256 internal constant MAX_TIMELOCK_DELAY = 30 days;
    uint256 internal constant MAX_PAUSE_DURATION = 7 days;

    error ParameterOutOfBounds(string param, uint256 value, uint256 min, uint256 max);

    /// @notice Validates alpha parameter
    /// @param alpha The alpha value to validate
    /// @return valid Whether the value is within bounds
    function validateAlpha(uint256 alpha) internal pure returns (bool valid) {
        valid = alpha >= MIN_ALPHA && alpha <= MAX_ALPHA;
    }

    /// @notice Validates threshold parameter
    /// @param thresholdVal The threshold value to validate
    /// @return valid Whether the value is within bounds
    function validateThreshold(uint256 thresholdVal) internal pure returns (bool valid) {
        valid = thresholdVal >= MIN_THRESHOLD && thresholdVal <= MAX_THRESHOLD;
    }

    /// @notice Validates a fee value
    /// @param fee The fee in BPS
    /// @return valid Whether the value is within bounds
    function validateFee(uint24 fee) internal pure returns (bool valid) {
        valid = fee >= MIN_FEE && fee <= MAX_FEE;
    }

    /// @notice Validates a base fee value
    /// @param baseFee The base fee in BPS
    /// @return valid Whether the value is within bounds
    function validateBaseFee(uint24 baseFee) internal pure returns (bool valid) {
        valid = baseFee >= MIN_BASE_FEE && baseFee <= MAX_BASE_FEE;
    }

    /// @notice Validates the protocol fee percentage
    /// @param protocolFee The protocol fee (0-50)
    /// @return valid Whether the value is within bounds
    function validateProtocolFee(uint8 protocolFee) internal pure returns (bool valid) {
        valid = protocolFee <= MAX_PROTOCOL_FEE;
    }

    /// @notice Validates the volatility multiplier
    /// @param multiplier The multiplier value
    /// @return valid Whether the value is within bounds
    function validateVolMultiplier(uint256 multiplier) internal pure returns (bool valid) {
        valid = multiplier <= MAX_VOL_MULTIPLIER;
    }

    /// @notice Validates the imbalance multiplier
    /// @param multiplier The multiplier value
    /// @return valid Whether the value is within bounds
    function validateImbalanceMultiplier(uint256 multiplier) internal pure returns (bool valid) {
        valid = multiplier <= MAX_IMBALANCE_MULTIPLIER;
    }

    /// @notice Validates a timelock delay
    /// @param delay The delay in seconds
    /// @return valid Whether the value is within bounds
    function validateTimelockDelay(uint256 delay) internal pure returns (bool valid) {
        valid = delay >= MIN_TIMELOCK_DELAY && delay <= MAX_TIMELOCK_DELAY;
    }

    /// @notice Validates all curve parameters at once
    /// @param alpha The alpha value
    /// @param thresholdVal The threshold value
    function enforceCurveParams(uint256 alpha, uint256 thresholdVal) internal pure {
        if (!validateAlpha(alpha)) {
            revert ParameterOutOfBounds("alpha", alpha, MIN_ALPHA, MAX_ALPHA);
        }
        if (!validateThreshold(thresholdVal)) {
            revert ParameterOutOfBounds("threshold", thresholdVal, MIN_THRESHOLD, MAX_THRESHOLD);
        }
    }

    /// @notice Validates all fee parameters at once
    /// @param baseFee The base fee
    /// @param minFee The minimum fee
    /// @param maxFee The maximum fee
    function enforceFeeParams(uint24 baseFee, uint24 minFee, uint24 maxFee) internal pure {
        if (!validateBaseFee(baseFee)) {
            revert ParameterOutOfBounds("baseFee", baseFee, MIN_BASE_FEE, MAX_BASE_FEE);
        }
        if (!validateFee(minFee)) {
            revert ParameterOutOfBounds("minFee", minFee, MIN_FEE, MAX_FEE);
        }
        if (!validateFee(maxFee)) {
            revert ParameterOutOfBounds("maxFee", maxFee, MIN_FEE, MAX_FEE);
        }
        if (minFee > baseFee || baseFee > maxFee) {
            revert ParameterOutOfBounds("feeOrdering", baseFee, minFee, maxFee);
        }
    }
}
