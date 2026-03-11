// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../interfaces/IHybridPool.sol";
import "../interfaces/ISwapCallback.sol";
import "../libraries/TransferHelper.sol";
import "../curve/TickMath.sol";

/// @title RangeOrder
/// @notice Limit-order emulation via single-sided concentrated liquidity
/// @dev A range order is a single-sided LP position placed in a narrow tick range.
///      When the price crosses the range, the position converts from tokenA to tokenB,
///      effectively acting as a limit order.
///
///      Example: Place a sell order for token0 at price P
///      → Provide only token0 in range [P, P+tickSpacing]
///      → When price rises through P, token0 is sold for token1
///      → Claim converts position to token1
contract RangeOrder is IMintCallback {
    /// @notice Order data for each range order
    struct Order {
        address owner;
        address pool;
        address token0;
        address token1;
        int24 tickLower;
        int24 tickUpper;
        bool zeroForOne;
        uint128 liquidity;
        bool filled;
        bool claimed;
    }

    /// @notice Next order ID
    uint256 public nextOrderId = 1;

    /// @notice All orders
    mapping(uint256 => Order) public orders;

    /// @notice User's order IDs
    mapping(address => uint256[]) public userOrders;

    error RangeOrderInvalidRange();
    error RangeOrderNotOwner();
    error RangeOrderAlreadyClaimed();
    error RangeOrderNotFilled();
    error RangeOrderZeroAmount();
    error RangeOrderInvalidDirection();

    event OrderPlaced(uint256 indexed orderId, address indexed owner, int24 tickLower, int24 tickUpper, bool zeroForOne, uint128 liquidity);
    event OrderClaimed(uint256 indexed orderId, address indexed owner, uint256 amount0, uint256 amount1);
    event OrderCancelled(uint256 indexed orderId, address indexed owner);

    struct MintCallbackData {
        address token;
        address payer;
    }

    /// @notice Places a range order (limit order emulation)
    /// @param pool The pool address
    /// @param token0 Token0 address
    /// @param token1 Token1 address
    /// @param tickLower The lower tick of the order range
    /// @param tickUpper The upper tick of the order range
    /// @param zeroForOne True if selling token0 for token1 (buy order for token1)
    /// @param amount The amount of tokens to provide
    /// @return orderId The ID of the placed order
    function placeRangeOrder(
        address pool,
        address token0,
        address token1,
        int24 tickLower,
        int24 tickUpper,
        bool zeroForOne,
        uint256 amount
    ) external returns (uint256 orderId) {
        if (amount == 0) revert RangeOrderZeroAmount();
        if (tickLower >= tickUpper) revert RangeOrderInvalidRange();

        IHybridPool hybridPool = IHybridPool(pool);
        (uint160 sqrtPriceX96,,,,,,) = hybridPool.slot0();
        int24 currentTick = TickMath.getTickAtSqrtRatio(sqrtPriceX96);

        // Validate direction: for zeroForOne, the range must be ABOVE current price
        // (we're providing token0 which will be converted to token1 as price rises)
        if (zeroForOne) {
            if (currentTick >= tickLower) revert RangeOrderInvalidDirection();
        } else {
            if (currentTick < tickUpper) revert RangeOrderInvalidDirection();
        }

        // Calculate liquidity from the single-sided amount
        uint128 liquidityAmount;
        if (zeroForOne) {
            // Providing token0, range above current price
            uint160 sqrtRatioAX96 = TickMath.getSqrtRatioAtTick(tickLower);
            uint160 sqrtRatioBX96 = TickMath.getSqrtRatioAtTick(tickUpper);
            uint256 intermediate = uint256(sqrtRatioAX96) * sqrtRatioBX96 / (1 << 96);
            liquidityAmount = uint128(amount * intermediate / (sqrtRatioBX96 - sqrtRatioAX96));
        } else {
            // Providing token1, range below current price
            uint160 sqrtRatioAX96 = TickMath.getSqrtRatioAtTick(tickLower);
            uint160 sqrtRatioBX96 = TickMath.getSqrtRatioAtTick(tickUpper);
            liquidityAmount = uint128(amount * (1 << 96) / (sqrtRatioBX96 - sqrtRatioAX96));
        }

        if (liquidityAmount == 0) revert RangeOrderZeroAmount();

        // Mint liquidity in pool
        address tokenToTransfer = zeroForOne ? token0 : token1;
        hybridPool.mint(
            address(this),
            tickLower,
            tickUpper,
            liquidityAmount,
            abi.encode(MintCallbackData({
                token: tokenToTransfer,
                payer: msg.sender
            }))
        );

        orderId = nextOrderId++;
        orders[orderId] = Order({
            owner: msg.sender,
            pool: pool,
            token0: token0,
            token1: token1,
            tickLower: tickLower,
            tickUpper: tickUpper,
            zeroForOne: zeroForOne,
            liquidity: liquidityAmount,
            filled: false,
            claimed: false
        });

        userOrders[msg.sender].push(orderId);

        emit OrderPlaced(orderId, msg.sender, tickLower, tickUpper, zeroForOne, liquidityAmount);
    }

    /// @notice Claims a filled range order
    /// @param orderId The order ID to claim
    /// @return amount0 The amount of token0 received
    /// @return amount1 The amount of token1 received
    function claimOrder(uint256 orderId) external returns (uint256 amount0, uint256 amount1) {
        Order storage order = orders[orderId];
        if (order.owner != msg.sender) revert RangeOrderNotOwner();
        if (order.claimed) revert RangeOrderAlreadyClaimed();

        IHybridPool pool = IHybridPool(order.pool);
        (uint160 sqrtPriceX96,,,,,,) = pool.slot0();
        int24 currentTick = TickMath.getTickAtSqrtRatio(sqrtPriceX96);

        // Check if the order is filled (price has crossed through the range)
        bool isFilled;
        if (order.zeroForOne) {
            // Selling token0: filled when price has risen past tickUpper
            isFilled = currentTick >= order.tickUpper;
        } else {
            // Selling token1: filled when price has dropped below tickLower
            isFilled = currentTick < order.tickLower;
        }

        if (!isFilled) revert RangeOrderNotFilled();

        // Burn the liquidity
        (amount0, amount1) = pool.burn(order.tickLower, order.tickUpper, order.liquidity);

        // Collect the tokens
        pool.collect(msg.sender, order.tickLower, order.tickUpper, type(uint128).max, type(uint128).max);

        order.filled = true;
        order.claimed = true;

        emit OrderClaimed(orderId, msg.sender, amount0, amount1);
    }

    /// @notice Cancels an unfilled range order
    /// @param orderId The order ID to cancel
    function cancelOrder(uint256 orderId) external {
        Order storage order = orders[orderId];
        if (order.owner != msg.sender) revert RangeOrderNotOwner();
        if (order.claimed) revert RangeOrderAlreadyClaimed();

        IHybridPool pool = IHybridPool(order.pool);

        // Burn liquidity and return tokens
        pool.burn(order.tickLower, order.tickUpper, order.liquidity);
        pool.collect(msg.sender, order.tickLower, order.tickUpper, type(uint128).max, type(uint128).max);

        order.claimed = true;

        emit OrderCancelled(orderId, msg.sender);
    }

    /// @notice Returns all order IDs for a user
    /// @param user The user address
    /// @return orderIds The order IDs
    function getUserOrders(address user) external view returns (uint256[] memory orderIds) {
        return userOrders[user];
    }

    /// @notice Checks if an order is currently filled
    /// @param orderId The order ID
    /// @return filled Whether the order has been filled
    function isOrderFilled(uint256 orderId) external view returns (bool filled) {
        Order storage order = orders[orderId];
        if (order.pool == address(0)) return false;

        IHybridPool pool = IHybridPool(order.pool);
        (uint160 sqrtPriceX96,,,,,,) = pool.slot0();
        int24 currentTick = TickMath.getTickAtSqrtRatio(sqrtPriceX96);

        if (order.zeroForOne) {
            filled = currentTick >= order.tickUpper;
        } else {
            filled = currentTick < order.tickLower;
        }
    }

    /// @inheritdoc IMintCallback
    function mintCallback(
        uint256 amount0Owed,
        uint256 amount1Owed,
        bytes calldata data
    ) external override {
        MintCallbackData memory decoded = abi.decode(data, (MintCallbackData));
        uint256 amountOwed = amount0Owed > 0 ? amount0Owed : amount1Owed;
        if (amountOwed > 0) {
            TransferHelper.safeTransferFrom(decoded.token, decoded.payer, msg.sender, amountOwed);
        }
    }
}
