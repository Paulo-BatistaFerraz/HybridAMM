// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title TransferHelper
/// @notice Safe ERC-20 transfer wrappers that handle non-standard tokens (missing return values)
/// @dev Uses low-level calls to be compatible with tokens like USDT that don't return bool
library TransferHelper {
    error TransferFailed();
    error TransferFromFailed();
    error ApproveFailed();

    /// @notice Safely transfers ERC-20 tokens from the contract
    /// @param token The token address
    /// @param to The recipient address
    /// @param amount The amount to transfer
    function safeTransfer(address token, address to, uint256 amount) internal {
        if (amount == 0) return;
        (bool success, bytes memory data) = token.call(
            abi.encodeWithSelector(
                // bytes4(keccak256("transfer(address,uint256)"))
                0xa9059cbb,
                to,
                amount
            )
        );
        if (!success || (data.length > 0 && !abi.decode(data, (bool)))) {
            revert TransferFailed();
        }
    }

    /// @notice Safely transfers ERC-20 tokens using transferFrom
    /// @param token The token address
    /// @param from The sender address
    /// @param to The recipient address
    /// @param amount The amount to transfer
    function safeTransferFrom(address token, address from, address to, uint256 amount) internal {
        if (amount == 0) return;
        (bool success, bytes memory data) = token.call(
            abi.encodeWithSelector(
                // bytes4(keccak256("transferFrom(address,address,uint256)"))
                0x23b872dd,
                from,
                to,
                amount
            )
        );
        if (!success || (data.length > 0 && !abi.decode(data, (bool)))) {
            revert TransferFromFailed();
        }
    }

    /// @notice Safely approves ERC-20 token spending
    /// @dev Handles tokens that require approval to be set to 0 first (like USDT)
    /// @param token The token address
    /// @param spender The spender address
    /// @param amount The amount to approve
    function safeApprove(address token, address spender, uint256 amount) internal {
        // First try setting to 0, then to the desired amount
        // This handles tokens like USDT that require 0 approval first
        (bool success, bytes memory data) = token.call(
            abi.encodeWithSelector(
                // bytes4(keccak256("approve(address,uint256)"))
                0x095ea7b3,
                spender,
                0
            )
        );
        // Only revert if this wasn't just a no-op
        if (!success && data.length > 0) {
            // Try without zeroing first
        }

        (success, data) = token.call(
            abi.encodeWithSelector(0x095ea7b3, spender, amount)
        );
        if (!success || (data.length > 0 && !abi.decode(data, (bool)))) {
            revert ApproveFailed();
        }
    }

    /// @notice Safely transfers ETH
    /// @param to The recipient address
    /// @param amount The amount of ETH to transfer
    function safeTransferETH(address to, uint256 amount) internal {
        if (amount == 0) return;
        (bool success,) = to.call{value: amount}(new bytes(0));
        if (!success) revert TransferFailed();
    }

    /// @notice Gets the balance of an ERC-20 token for this contract
    /// @param token The token address
    /// @return balance The token balance
    function getBalance(address token) internal view returns (uint256 balance) {
        (bool success, bytes memory data) = token.staticcall(
            abi.encodeWithSelector(
                // bytes4(keccak256("balanceOf(address)"))
                0x70a08231,
                address(this)
            )
        );
        if (success && data.length >= 32) {
            balance = abi.decode(data, (uint256));
        }
    }
}
