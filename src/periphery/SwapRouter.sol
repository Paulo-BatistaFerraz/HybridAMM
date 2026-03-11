// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../interfaces/ISwapRouter.sol";
import "../interfaces/IHybridPool.sol";
import "../interfaces/IPoolFactory.sol";
import "../interfaces/ISwapCallback.sol";
import "../libraries/TransferHelper.sol";
import "../libraries/SafeCastLib.sol";
import "../curve/TickMath.sol";

/// @title SwapRouter
/// @notice Single-hop and multi-hop swap execution with deadline and slippage protection
/// @dev Implements ISwapCallback to handle the token transfer pattern. Multi-hop swaps
///      use encoded paths: abi.encodePacked(token0, fee0, token1, fee1, token2).
contract SwapRouter is ISwapRouter, ISwapCallback {
    using SafeCastLib for uint256;

    /// @notice The pool factory (used to find pools)
    address public immutable factory;

    /// @dev Minimum sqrt ratio (for token0 -> token1 swaps)
    uint160 private constant MIN_SQRT_RATIO = 4295128740;
    /// @dev Maximum sqrt ratio (for token1 -> token0 swaps)
    uint160 private constant MAX_SQRT_RATIO = 1461446703485210103287273052203988822378723970341;

    /// @dev Temporary storage for swap callback data
    struct SwapCallbackData {
        bytes path;
        address payer;
    }

    error SwapRouterExpired();
    error SwapRouterInsufficientOutput();
    error SwapRouterExcessiveInput();
    error SwapRouterInvalidPath();
    error SwapRouterPoolNotFound();

    modifier checkDeadline(uint256 deadline) {
        if (block.timestamp > deadline) revert SwapRouterExpired();
        _;
    }

    constructor(address _factory) {
        factory = _factory;
    }

    /// @inheritdoc ISwapRouter
    function exactInputSingle(ExactInputSingleParams calldata params)
        external
        payable
        override
        checkDeadline(params.deadline)
        returns (uint256 amountOut)
    {
        amountOut = _exactInputSingle(
            params.tokenIn,
            params.tokenOut,
            params.fee,
            params.recipient,
            params.amountIn,
            params.amountOutMinimum,
            params.sqrtPriceLimitX96
        );

        emit SwapExecuted(params.tokenIn, params.tokenOut, params.recipient, params.amountIn, amountOut);
    }

    /// @inheritdoc ISwapRouter
    function exactInput(ExactInputParams calldata params)
        external
        payable
        override
        checkDeadline(params.deadline)
        returns (uint256 amountOut)
    {
        address payer = msg.sender;
        uint256 amountIn = params.amountIn;
        bytes memory path = params.path;

        while (true) {
            bool hasMultiplePools = path.length > 43; // 20 + 3 + 20 = 43 is single hop

            // Decode current hop
            (address tokenIn, uint24 fee, address tokenOut) = _decodePath(path);

            // Determine recipient: next pool or final recipient
            address recipient = hasMultiplePools ? address(this) : params.recipient;

            amountOut = _exactInputSingle(
                tokenIn,
                tokenOut,
                fee,
                recipient,
                amountIn,
                0, // Intermediate slippage check deferred to end
                0  // No price limit for intermediate hops
            );

            if (hasMultiplePools) {
                payer = address(this);
                amountIn = amountOut;
                // Advance path by one hop (20 + 3 = 23 bytes)
                path = _skipToken(path);
            } else {
                break;
            }
        }

        if (amountOut < params.amountOutMinimum) revert SwapRouterInsufficientOutput();
    }

    /// @inheritdoc ISwapRouter
    function exactOutputSingle(ExactOutputSingleParams calldata params)
        external
        payable
        override
        checkDeadline(params.deadline)
        returns (uint256 amountIn)
    {
        amountIn = _exactOutputSingle(
            params.tokenIn,
            params.tokenOut,
            params.fee,
            params.recipient,
            params.amountOut,
            params.amountInMaximum,
            params.sqrtPriceLimitX96
        );

        emit SwapExecuted(params.tokenIn, params.tokenOut, params.recipient, amountIn, params.amountOut);
    }

    /// @inheritdoc ISwapRouter
    function exactOutput(ExactOutputParams calldata params)
        external
        payable
        override
        checkDeadline(params.deadline)
        returns (uint256 amountIn)
    {
        // Exact output multi-hop swaps are executed in reverse
        // Path is encoded in reverse: tokenOut, fee, ..., tokenIn
        bytes memory path = params.path;
        uint256 amountOut = params.amountOut;

        while (true) {
            bool hasMultiplePools = path.length > 43;

            (address tokenOut, uint24 fee, address tokenIn) = _decodePath(path);

            uint256 stepAmountIn = _exactOutputSingle(
                tokenIn,
                tokenOut,
                fee,
                hasMultiplePools ? address(this) : params.recipient,
                amountOut,
                type(uint256).max,
                0
            );

            if (hasMultiplePools) {
                amountOut = stepAmountIn;
                path = _skipToken(path);
            } else {
                amountIn = stepAmountIn;
                break;
            }
        }

        if (amountIn > params.amountInMaximum) revert SwapRouterExcessiveInput();
    }

    /// @inheritdoc ISwapCallback
    function swapCallback(
        int256 amount0Delta,
        int256 amount1Delta,
        bytes calldata data
    ) external override {
        SwapCallbackData memory decoded = abi.decode(data, (SwapCallbackData));

        (address tokenIn,,) = _decodePath(decoded.path);

        // Determine which amount needs to be paid
        uint256 amountToPay = amount0Delta > 0 ? uint256(amount0Delta) : uint256(amount1Delta);

        if (decoded.payer == address(this)) {
            // Pay from router's balance (multi-hop intermediate)
            TransferHelper.safeTransfer(tokenIn, msg.sender, amountToPay);
        } else {
            // Pay from original sender
            TransferHelper.safeTransferFrom(tokenIn, decoded.payer, msg.sender, amountToPay);
        }
    }

    // ============ Internal ============

    function _exactInputSingle(
        address tokenIn,
        address tokenOut,
        uint24 fee,
        address recipient,
        uint256 amountIn,
        uint256 amountOutMinimum,
        uint160 sqrtPriceLimitX96
    ) internal returns (uint256 amountOut) {
        address pool = IPoolFactory(factory).getPool(tokenIn, tokenOut, fee);
        if (pool == address(0)) revert SwapRouterPoolNotFound();

        bool zeroForOne = tokenIn < tokenOut;

        if (sqrtPriceLimitX96 == 0) {
            sqrtPriceLimitX96 = zeroForOne ? MIN_SQRT_RATIO : MAX_SQRT_RATIO;
        }

        (int256 amount0, int256 amount1) = IHybridPool(pool).swap(
            recipient,
            zeroForOne,
            int256(amountIn),
            sqrtPriceLimitX96,
            abi.encode(SwapCallbackData({
                path: abi.encodePacked(tokenIn, fee, tokenOut),
                payer: msg.sender
            }))
        );

        amountOut = uint256(-(zeroForOne ? amount1 : amount0));
        if (amountOut < amountOutMinimum) revert SwapRouterInsufficientOutput();
    }

    function _exactOutputSingle(
        address tokenIn,
        address tokenOut,
        uint24 fee,
        address recipient,
        uint256 amountOut,
        uint256 amountInMaximum,
        uint160 sqrtPriceLimitX96
    ) internal returns (uint256 amountIn) {
        address pool = IPoolFactory(factory).getPool(tokenIn, tokenOut, fee);
        if (pool == address(0)) revert SwapRouterPoolNotFound();

        bool zeroForOne = tokenIn < tokenOut;

        if (sqrtPriceLimitX96 == 0) {
            sqrtPriceLimitX96 = zeroForOne ? MIN_SQRT_RATIO : MAX_SQRT_RATIO;
        }

        (int256 amount0, int256 amount1) = IHybridPool(pool).swap(
            recipient,
            zeroForOne,
            -int256(amountOut),
            sqrtPriceLimitX96,
            abi.encode(SwapCallbackData({
                path: abi.encodePacked(tokenIn, fee, tokenOut),
                payer: msg.sender
            }))
        );

        amountIn = uint256(zeroForOne ? amount0 : amount1);
        if (amountIn > amountInMaximum) revert SwapRouterExcessiveInput();
    }

    /// @dev Decodes the first pool in the path
    function _decodePath(bytes memory path) internal pure returns (address tokenA, uint24 fee, address tokenB) {
        if (path.length < 43) revert SwapRouterInvalidPath();

        assembly {
            tokenA := mload(add(path, 20))
            fee := mload(add(path, 23))
            tokenB := mload(add(path, 43))
        }
        // Clean upper bits
        tokenA = address(uint160(uint256(uint160(tokenA))));
        fee = uint24(fee >> 232);
        tokenB = address(uint160(uint256(uint160(tokenB))));
    }

    /// @dev Skips one token+fee in the path
    function _skipToken(bytes memory path) internal pure returns (bytes memory) {
        uint256 newLen = path.length - 23;
        bytes memory newPath = new bytes(newLen);
        for (uint256 i = 0; i < newLen; i++) {
            newPath[i] = path[i + 23];
        }
        return newPath;
    }
}
