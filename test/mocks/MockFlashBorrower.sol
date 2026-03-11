// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../../src/interfaces/ISwapCallback.sol";
import "../../src/interfaces/IHybridPool.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// @title MockFlashBorrower
/// @notice Mock flash loan borrower for testing
contract MockFlashBorrower is IFlashCallback {
    bool public shouldRepay = true;
    bool public callbackCalled;
    uint256 public lastFee0;
    uint256 public lastFee1;

    function setRepay(bool _shouldRepay) external {
        shouldRepay = _shouldRepay;
    }

    function initiateFlash(address pool, uint256 amount0, uint256 amount1) external {
        IHybridPool(pool).flash(address(this), amount0, amount1, "");
    }

    function flashCallback(uint256 fee0, uint256 fee1, bytes calldata) external override {
        callbackCalled = true;
        lastFee0 = fee0;
        lastFee1 = fee1;

        if (shouldRepay) {
            // Repay the flash loan + fees
            // In tests, the borrower would have been pre-funded with enough tokens
            address pool = msg.sender;
            // Try to get token addresses from pool and transfer back
            // For testing, we assume tokens are already in this contract
        }
    }
}
