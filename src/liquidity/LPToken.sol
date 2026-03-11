// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "@openzeppelin/contracts/token/ERC20/extensions/ERC20Permit.sol";

/// @title LPToken
/// @notice Fungible ERC-20 LP token for full-range liquidity positions
/// @dev Represents proportional share of the entire pool. Used as the simple LP model
///      (as opposed to concentrated liquidity NFTs). Includes ERC-2612 permit for gasless approvals.
contract LPToken is ERC20, ERC20Permit {
    /// @notice The pool this LP token represents
    address public immutable pool;

    /// @notice The address authorized to mint/burn (the LiquidityManager)
    address public immutable minter;

    error LPTokenUnauthorized();
    error LPTokenZeroAmount();
    error LPTokenZeroAddress();

    modifier onlyMinter() {
        if (msg.sender != minter) revert LPTokenUnauthorized();
        _;
    }

    /// @notice Creates a new LP token
    /// @param _name The token name
    /// @param _symbol The token symbol
    /// @param _pool The pool address this LP token represents
    /// @param _minter The authorized minter/burner address
    constructor(
        string memory _name,
        string memory _symbol,
        address _pool,
        address _minter
    ) ERC20(_name, _symbol) ERC20Permit(_name) {
        if (_pool == address(0) || _minter == address(0)) revert LPTokenZeroAddress();
        pool = _pool;
        minter = _minter;
    }

    /// @notice Mints LP tokens to a recipient
    /// @dev Only callable by the authorized minter (LiquidityManager)
    /// @param to The recipient address
    /// @param amount The amount of LP tokens to mint
    function mint(address to, uint256 amount) external onlyMinter {
        if (amount == 0) revert LPTokenZeroAmount();
        if (to == address(0)) revert LPTokenZeroAddress();
        _mint(to, amount);
    }

    /// @notice Burns LP tokens from an address
    /// @dev Only callable by the authorized minter (LiquidityManager)
    /// @param from The address to burn from
    /// @param amount The amount of LP tokens to burn
    function burn(address from, uint256 amount) external onlyMinter {
        if (amount == 0) revert LPTokenZeroAmount();
        _burn(from, amount);
    }

    /// @notice Calculates the LP share for a given deposit
    /// @dev shares = amount * totalSupply / totalLiquidity
    ///      If totalSupply is 0, shares = amount (first deposit)
    /// @param depositAmount The amount being deposited (geometric mean of token amounts)
    /// @param totalLiquidity The current total liquidity in the pool
    /// @return shares The amount of LP tokens to mint
    function calculateShares(
        uint256 depositAmount,
        uint256 totalLiquidity
    ) external view returns (uint256 shares) {
        uint256 supply = totalSupply();
        if (supply == 0 || totalLiquidity == 0) {
            // First deposit — mint proportional to deposit
            shares = depositAmount;
        } else {
            shares = (depositAmount * supply) / totalLiquidity;
        }
    }

    /// @notice Calculates the withdrawal amount for a given LP token burn
    /// @param shareAmount The amount of LP tokens being burned
    /// @param totalLiquidity The current total liquidity
    /// @return withdrawAmount The proportional liquidity amount
    function calculateWithdrawal(
        uint256 shareAmount,
        uint256 totalLiquidity
    ) external view returns (uint256 withdrawAmount) {
        uint256 supply = totalSupply();
        if (supply == 0) return 0;
        withdrawAmount = (shareAmount * totalLiquidity) / supply;
    }
}
