// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../libraries/TransferHelper.sol";
import "../libraries/FullMath.sol";

/// @title FeeDistributor
/// @notice Splits collected fees between LPs, protocol treasury, and referrers
/// @dev The fee distribution model:
///      - LP share: 100% - protocolFee - referralFee (majority goes to LPs)
///      - Protocol share: 0-50% of total fees (governance-controlled)
///      - Referral share: 0-10% of total fees (per-trade, optional)
contract FeeDistributor {
    using FullMath for uint256;

    uint256 internal constant BPS = 10000;

    /// @notice Protocol fee as percentage of total LP fees (0-5000 BPS = 0-50%)
    uint256 public protocolFeePortion;

    /// @notice Referral fee as percentage of total LP fees (0-1000 BPS = 0-10%)
    uint256 public referralFeePortion;

    /// @notice Protocol treasury address
    address public treasury;

    /// @notice Governance address
    address public governor;

    /// @notice Accumulated protocol fees per token
    mapping(address => uint256) public accumulatedProtocolFees;

    /// @notice Accumulated referral fees per referrer per token
    mapping(address => mapping(address => uint256)) public accumulatedReferralFees;

    error FeeDistributorUnauthorized();
    error FeeDistributorInvalidFee();
    error FeeDistributorZeroAddress();

    event ProtocolFeeUpdated(uint256 oldFee, uint256 newFee);
    event ReferralFeeUpdated(uint256 oldFee, uint256 newFee);
    event ProtocolFeesCollected(address indexed token, address indexed recipient, uint256 amount);
    event ReferralFeesCollected(address indexed referrer, address indexed token, uint256 amount);
    event FeesDistributed(address indexed token, uint256 lpAmount, uint256 protocolAmount, uint256 referralAmount);

    modifier onlyGovernor() {
        if (msg.sender != governor) revert FeeDistributorUnauthorized();
        _;
    }

    /// @param _treasury The protocol treasury address
    /// @param _governor The governance address
    /// @param _protocolFeePortion Initial protocol fee portion (BPS)
    /// @param _referralFeePortion Initial referral fee portion (BPS)
    constructor(
        address _treasury,
        address _governor,
        uint256 _protocolFeePortion,
        uint256 _referralFeePortion
    ) {
        if (_treasury == address(0) || _governor == address(0)) revert FeeDistributorZeroAddress();
        if (_protocolFeePortion > 5000) revert FeeDistributorInvalidFee();
        if (_referralFeePortion > 1000) revert FeeDistributorInvalidFee();

        treasury = _treasury;
        governor = _governor;
        protocolFeePortion = _protocolFeePortion;
        referralFeePortion = _referralFeePortion;
    }

    /// @notice Distributes fee amounts between LP, protocol, and referrer
    /// @param totalFee The total fee amount collected
    /// @param token The token address of the fee
    /// @param referrer The referrer address (address(0) if none)
    /// @return lpFee The amount going to LPs
    /// @return protocolFee The amount going to protocol
    /// @return referralFee The amount going to referrer
    function distributeFee(
        uint256 totalFee,
        address token,
        address referrer
    ) external returns (uint256 lpFee, uint256 protocolFee, uint256 referralFee) {
        // Protocol portion
        protocolFee = FullMath.mulDiv(totalFee, protocolFeePortion, BPS);
        accumulatedProtocolFees[token] += protocolFee;

        // Referral portion (only if referrer exists)
        if (referrer != address(0) && referralFeePortion > 0) {
            referralFee = FullMath.mulDiv(totalFee, referralFeePortion, BPS);
            accumulatedReferralFees[referrer][token] += referralFee;
        }

        // Remainder to LPs
        lpFee = totalFee - protocolFee - referralFee;

        emit FeesDistributed(token, lpFee, protocolFee, referralFee);
    }

    /// @notice Collects accumulated protocol fees
    /// @param token The token to collect
    /// @param recipient The recipient address
    function collectProtocolFees(address token, address recipient) external onlyGovernor {
        uint256 amount = accumulatedProtocolFees[token];
        if (amount == 0) return;

        accumulatedProtocolFees[token] = 0;
        TransferHelper.safeTransfer(token, recipient, amount);

        emit ProtocolFeesCollected(token, recipient, amount);
    }

    /// @notice Allows a referrer to collect their accumulated fees
    /// @param token The token to collect
    function collectReferralFees(address token) external {
        uint256 amount = accumulatedReferralFees[msg.sender][token];
        if (amount == 0) return;

        accumulatedReferralFees[msg.sender][token] = 0;
        TransferHelper.safeTransfer(token, msg.sender, amount);

        emit ReferralFeesCollected(msg.sender, token, amount);
    }

    /// @notice Sets the protocol fee portion (governance only)
    /// @param newPortion The new portion in BPS (max 5000 = 50%)
    function setProtocolFee(uint256 newPortion) external onlyGovernor {
        if (newPortion > 5000) revert FeeDistributorInvalidFee();
        uint256 old = protocolFeePortion;
        protocolFeePortion = newPortion;
        emit ProtocolFeeUpdated(old, newPortion);
    }

    /// @notice Sets the referral fee portion (governance only)
    /// @param newPortion The new portion in BPS (max 1000 = 10%)
    function setReferralFee(uint256 newPortion) external onlyGovernor {
        if (newPortion > 1000) revert FeeDistributorInvalidFee();
        uint256 old = referralFeePortion;
        referralFeePortion = newPortion;
        emit ReferralFeeUpdated(old, newPortion);
    }

    /// @notice Updates the treasury address (governance only)
    /// @param newTreasury The new treasury address
    function setTreasury(address newTreasury) external onlyGovernor {
        if (newTreasury == address(0)) revert FeeDistributorZeroAddress();
        treasury = newTreasury;
    }

    /// @notice Transfers governor role
    /// @param newGovernor The new governor
    function setGovernor(address newGovernor) external onlyGovernor {
        if (newGovernor == address(0)) revert FeeDistributorZeroAddress();
        governor = newGovernor;
    }
}
