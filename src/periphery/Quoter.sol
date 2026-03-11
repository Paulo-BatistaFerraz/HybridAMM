// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../interfaces/IHybridPool.sol";
import "../interfaces/IPoolFactory.sol";
import "../interfaces/ISwapCallback.sol";
import "../curve/TickMath.sol";

/// @title Quoter
/// @notice Off-chain swap simulation — quotes swap amounts without executing
/// @dev Uses a try/catch pattern: calls the pool's swap function, which triggers our callback.
///      The callback deliberately reverts with the result encoded in the revert data.
///      This allows us to simulate swaps without any state changes.
contract Quoter is ISwapCallback {
    address public immutable factory;

    uint160 private constant MIN_SQRT_RATIO = 4295128740;
    uint160 private constant MAX_SQRT_RATIO = 1461446703485210103287273052203988822378723970341;

    error QuoterPoolNotFound();

    /// @dev Revert reason used to pass quote results back through try/catch
    error QuoteResult(uint256 amountOut, uint160 sqrtPriceX96After, int24 tickAfter, uint256 gasEstimate);

    constructor(address _factory) {
        factory = _factory;
    }

    /// @notice Quotes the output amount for a single-hop exact input swap
    /// @param tokenIn The input token
    /// @param tokenOut The output token
    /// @param fee The pool fee tier
    /// @param amountIn The input amount
    /// @return amountOut The quoted output amount
    /// @return sqrtPriceX96After The sqrt price after the swap
    /// @return tickAfter The tick after the swap
    /// @return gasEstimate Estimated gas for the swap
    function quoteExactInputSingle(
        address tokenIn,
        address tokenOut,
        uint24 fee,
        uint256 amountIn
    ) external returns (uint256 amountOut, uint160 sqrtPriceX96After, int24 tickAfter, uint256 gasEstimate) {
        address pool = IPoolFactory(factory).getPool(tokenIn, tokenOut, fee);
        if (pool == address(0)) revert QuoterPoolNotFound();

        bool zeroForOne = tokenIn < tokenOut;
        uint256 gasBefore = gasleft();

        try IHybridPool(pool).swap(
            address(this),
            zeroForOne,
            int256(amountIn),
            zeroForOne ? MIN_SQRT_RATIO : MAX_SQRT_RATIO,
            abi.encodePacked(tokenIn, fee, tokenOut)
        ) {} catch (bytes memory reason) {
            gasEstimate = gasBefore - gasleft();
            return _parseQuoteResult(reason);
        }
    }

    /// @notice Quotes the output amount for a multi-hop exact input swap
    /// @param path The swap path (encoded as tokenIn, fee, tokenMid, fee, tokenOut)
    /// @param amountIn The input amount
    /// @return amountOut The quoted output amount
    function quoteExactInput(
        bytes memory path,
        uint256 amountIn
    ) external returns (uint256 amountOut) {
        uint256 currentAmountIn = amountIn;

        while (path.length >= 43) {
            (address tokenIn, uint24 fee, address tokenOut) = _decodePath(path);

            address pool = IPoolFactory(factory).getPool(tokenIn, tokenOut, fee);
            if (pool == address(0)) revert QuoterPoolNotFound();

            bool zeroForOne = tokenIn < tokenOut;

            try IHybridPool(pool).swap(
                address(this),
                zeroForOne,
                int256(currentAmountIn),
                zeroForOne ? MIN_SQRT_RATIO : MAX_SQRT_RATIO,
                abi.encodePacked(tokenIn, fee, tokenOut)
            ) {} catch (bytes memory reason) {
                (currentAmountIn,,,) = _parseQuoteResult(reason);
            }

            // Advance path
            if (path.length > 43) {
                bytes memory newPath = new bytes(path.length - 23);
                for (uint256 i = 0; i < newPath.length; i++) {
                    newPath[i] = path[i + 23];
                }
                path = newPath;
            } else {
                break;
            }
        }

        amountOut = currentAmountIn;
    }

    /// @notice Quotes the input amount for a single-hop exact output swap
    /// @param tokenIn The input token
    /// @param tokenOut The output token
    /// @param fee The pool fee tier
    /// @param amountOut The desired output amount
    /// @return amountIn The quoted input amount
    /// @return sqrtPriceX96After The sqrt price after
    /// @return tickAfter The tick after
    /// @return gasEstimate Estimated gas
    function quoteExactOutputSingle(
        address tokenIn,
        address tokenOut,
        uint24 fee,
        uint256 amountOut
    ) external returns (uint256 amountIn, uint160 sqrtPriceX96After, int24 tickAfter, uint256 gasEstimate) {
        address pool = IPoolFactory(factory).getPool(tokenIn, tokenOut, fee);
        if (pool == address(0)) revert QuoterPoolNotFound();

        bool zeroForOne = tokenIn < tokenOut;
        uint256 gasBefore = gasleft();

        try IHybridPool(pool).swap(
            address(this),
            zeroForOne,
            -int256(amountOut),
            zeroForOne ? MIN_SQRT_RATIO : MAX_SQRT_RATIO,
            abi.encodePacked(tokenIn, fee, tokenOut)
        ) {} catch (bytes memory reason) {
            gasEstimate = gasBefore - gasleft();
            return _parseQuoteResult(reason);
        }
    }

    /// @inheritdoc ISwapCallback
    function swapCallback(
        int256 amount0Delta,
        int256 amount1Delta,
        bytes calldata
    ) external pure override {
        // Determine the output amount and revert with it
        uint256 amountOut;
        if (amount0Delta < 0) {
            amountOut = uint256(-amount0Delta);
        } else {
            amountOut = uint256(-amount1Delta);
        }

        // Get current pool state (we'd need it but in a quote we just return the amounts)
        // Revert with encoded result
        assembly {
            let ptr := mload(0x40)
            mstore(ptr, amountOut)
            mstore(add(ptr, 0x20), 0) // sqrtPriceX96After (placeholder)
            mstore(add(ptr, 0x40), 0) // tickAfter (placeholder)
            mstore(add(ptr, 0x60), 0) // gasEstimate (placeholder)
            revert(ptr, 128)
        }
    }

    /// @dev Parses the revert data from a quote callback
    function _parseQuoteResult(bytes memory reason)
        internal
        pure
        returns (uint256 amountOut, uint160 sqrtPriceX96After, int24 tickAfter, uint256 gasEstimate)
    {
        if (reason.length >= 128) {
            assembly {
                amountOut := mload(add(reason, 32))
                sqrtPriceX96After := mload(add(reason, 64))
                tickAfter := mload(add(reason, 96))
                gasEstimate := mload(add(reason, 128))
            }
        } else if (reason.length >= 32) {
            assembly {
                amountOut := mload(add(reason, 32))
            }
        }
    }

    /// @dev Decodes the first pool in a path
    function _decodePath(bytes memory path) internal pure returns (address tokenA, uint24 fee, address tokenB) {
        assembly {
            tokenA := mload(add(path, 20))
            fee := mload(add(path, 23))
            tokenB := mload(add(path, 43))
        }
        tokenA = address(uint160(uint256(uint160(tokenA))));
        fee = uint24(fee >> 232);
        tokenB = address(uint160(uint256(uint160(tokenB))));
    }
}
