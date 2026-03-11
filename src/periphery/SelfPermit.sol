// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/token/ERC20/extensions/IERC20Permit.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// @title SelfPermit
/// @notice Enables EIP-2612 permit integration for gasless token approvals
/// @dev Wraps the ERC20 permit() call, allowing approve + swap in a single transaction.
///      If the token doesn't support permit, the call will fail gracefully.
abstract contract SelfPermit {
    /// @notice Calls permit on a token with EIP-2612 support
    /// @param token The token to permit
    /// @param value The amount to permit
    /// @param deadline The permit deadline
    /// @param v The recovery byte of the signature
    /// @param r Half of the ECDSA signature pair
    /// @param s Half of the ECDSA signature pair
    function selfPermit(
        address token,
        uint256 value,
        uint256 deadline,
        uint8 v,
        bytes32 r,
        bytes32 s
    ) external payable {
        IERC20Permit(token).permit(msg.sender, address(this), value, deadline, v, r, s);
    }

    /// @notice Calls permit only if the current allowance is insufficient
    /// @dev Useful to avoid unnecessary permit calls when allowance already exists
    /// @param token The token to permit
    /// @param value The required allowance
    /// @param deadline The permit deadline
    /// @param v The recovery byte of the signature
    /// @param r Half of the ECDSA signature pair
    /// @param s Half of the ECDSA signature pair
    function selfPermitIfNecessary(
        address token,
        uint256 value,
        uint256 deadline,
        uint8 v,
        bytes32 r,
        bytes32 s
    ) external payable {
        uint256 currentAllowance = IERC20(token).allowance(msg.sender, address(this));
        if (currentAllowance < value) {
            IERC20Permit(token).permit(msg.sender, address(this), value, deadline, v, r, s);
        }
    }

    /// @notice Calls permit with type(uint256).max for unlimited approval
    /// @param token The token to permit
    /// @param deadline The permit deadline
    /// @param v The recovery byte
    /// @param r Half of the ECDSA signature pair
    /// @param s Half of the ECDSA signature pair
    function selfPermitAllowed(
        address token,
        uint256 deadline,
        uint8 v,
        bytes32 r,
        bytes32 s
    ) external payable {
        IERC20Permit(token).permit(msg.sender, address(this), type(uint256).max, deadline, v, r, s);
    }

    /// @notice Calls permit with max value only if necessary
    /// @param token The token to permit
    /// @param deadline The permit deadline
    /// @param v The recovery byte
    /// @param r Half of the ECDSA signature pair
    /// @param s Half of the ECDSA signature pair
    function selfPermitAllowedIfNecessary(
        address token,
        uint256 deadline,
        uint8 v,
        bytes32 r,
        bytes32 s
    ) external payable {
        uint256 currentAllowance = IERC20(token).allowance(msg.sender, address(this));
        if (currentAllowance < type(uint256).max / 2) {
            IERC20Permit(token).permit(msg.sender, address(this), type(uint256).max, deadline, v, r, s);
        }
    }
}
