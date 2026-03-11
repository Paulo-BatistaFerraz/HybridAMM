// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../interfaces/ISwapCallback.sol";
import "../libraries/TransferHelper.sol";
import "../libraries/FullMath.sol";

/// @title FlashLoan
/// @notice Flash loan functionality for the HybridPool
/// @dev Implements uncollateralized flash loans. Tokens are transferred to the borrower,
///      then the callback is called. The borrower must repay the loan plus fee in the
///      same transaction or the transaction reverts.
abstract contract FlashLoan {
    uint256 internal constant FEE_DENOMINATOR = 1_000_000;

    error FlashLoanInsufficientRepayment(address token, uint256 required, uint256 actual);
    error FlashLoanCallbackFailed();
    error FlashLoanReentrancy();

    /// @notice Emitted on flash loan execution
    event Flash(
        address indexed sender,
        address indexed recipient,
        uint256 amount0,
        uint256 amount1,
        uint256 paid0,
        uint256 paid1
    );

    /// @notice Execute a flash loan
    /// @dev Transfers the requested amounts, calls the callback, then verifies repayment.
    ///      The callback must ensure the pool has received at least the borrowed amount + fee.
    /// @param recipient The address to receive the flash loan tokens
    /// @param amount0 The amount of token0 to lend
    /// @param amount1 The amount of token1 to lend
    /// @param data Arbitrary data passed to the callback
    /// @param token0Addr The address of token0
    /// @param token1Addr The address of token1
    /// @param feeBps The fee in basis points
    function _executeFlash(
        address recipient,
        uint256 amount0,
        uint256 amount1,
        bytes calldata data,
        address token0Addr,
        address token1Addr,
        uint256 feeBps
    ) internal {
        // Get balances before
        uint256 balance0Before = TransferHelper.getBalance(token0Addr);
        uint256 balance1Before = TransferHelper.getBalance(token1Addr);

        // Calculate required fees
        uint256 fee0 = FullMath.mulDivRoundingUp(amount0, feeBps, FEE_DENOMINATOR);
        uint256 fee1 = FullMath.mulDivRoundingUp(amount1, feeBps, FEE_DENOMINATOR);

        // Transfer tokens to recipient
        if (amount0 > 0) TransferHelper.safeTransfer(token0Addr, recipient, amount0);
        if (amount1 > 0) TransferHelper.safeTransfer(token1Addr, recipient, amount1);

        // Call the callback — borrower must repay in this callback
        IFlashCallback(msg.sender).flashCallback(fee0, fee1, data);

        // Verify repayment
        uint256 balance0After = TransferHelper.getBalance(token0Addr);
        uint256 balance1After = TransferHelper.getBalance(token1Addr);

        uint256 paid0;
        uint256 paid1;

        if (balance0After < balance0Before + fee0) {
            revert FlashLoanInsufficientRepayment(token0Addr, balance0Before + fee0, balance0After);
        }
        paid0 = balance0After - balance0Before;

        if (balance1After < balance1Before + fee1) {
            revert FlashLoanInsufficientRepayment(token1Addr, balance1Before + fee1, balance1After);
        }
        paid1 = balance1After - balance1Before;

        emit Flash(msg.sender, recipient, amount0, amount1, paid0, paid1);
    }
}
