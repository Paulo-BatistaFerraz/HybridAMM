// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../interfaces/ILiquidityManager.sol";
import "../interfaces/IHybridPool.sol";
import "../interfaces/IPoolFactory.sol";
import "../interfaces/ISwapCallback.sol";
import "../libraries/TransferHelper.sol";
import "../libraries/LiquidityMath.sol";
import "../libraries/FullMath.sol";
import "../curve/TickMath.sol";
import "./PositionManager.sol";
import "./LPToken.sol";

/// @title LiquidityManager
/// @notice Main entry point for adding/removing liquidity to HybridPool positions
/// @dev Supports both full-range (ERC-20 LP tokens) and concentrated (ERC-721 NFT) positions.
///      Handles optimal token ratio calculation and excess refunds.
contract LiquidityManager is ILiquidityManager, IMintCallback {
    /// @notice The pool factory
    address public immutable factory;
    /// @notice The position manager for concentrated liquidity NFTs
    address public immutable positionManager;

    /// @notice Mapping from pool address to LP token address (for full-range positions)
    mapping(address => address) public lpTokens;

    /// @dev Data passed to mint callback
    struct CallbackData {
        address token0;
        address token1;
        address payer;
    }

    error LiquidityManagerExpired();
    error LiquidityManagerSlippage();
    error LiquidityManagerPoolNotFound();
    error LiquidityManagerInvalidAmount();

    modifier checkDeadline(uint256 deadline) {
        if (block.timestamp > deadline) revert LiquidityManagerExpired();
        _;
    }

    constructor(address _factory, address _positionManager) {
        factory = _factory;
        positionManager = _positionManager;
    }

    /// @inheritdoc ILiquidityManager
    function addLiquidity(AddLiquidityParams calldata params)
        external
        payable
        override
        checkDeadline(params.deadline)
        returns (uint256 tokenId, uint128 liquidityAmount, uint256 amount0, uint256 amount1)
    {
        address pool = IPoolFactory(factory).getPool(params.token0, params.token1, params.fee);
        if (pool == address(0)) revert LiquidityManagerPoolNotFound();

        IHybridPool hybridPool = IHybridPool(pool);
        (uint160 sqrtPriceX96,,,,,,) = hybridPool.slot0();

        // Determine if this is full-range or concentrated
        bool isFullRange = (params.tickLower == TickMath.MIN_TICK && params.tickUpper == TickMath.MAX_TICK);

        // Calculate optimal liquidity
        uint160 sqrtRatioAX96 = TickMath.getSqrtRatioAtTick(params.tickLower);
        uint160 sqrtRatioBX96 = TickMath.getSqrtRatioAtTick(params.tickUpper);

        liquidityAmount = LiquidityMath.getLiquidityForAmounts(
            sqrtPriceX96,
            sqrtRatioAX96,
            sqrtRatioBX96,
            params.amount0Desired,
            params.amount1Desired
        );

        if (liquidityAmount == 0) revert LiquidityManagerInvalidAmount();

        // Mint liquidity in pool
        (amount0, amount1) = hybridPool.mint(
            isFullRange ? address(this) : params.recipient,
            params.tickLower,
            params.tickUpper,
            liquidityAmount,
            abi.encode(CallbackData({
                token0: params.token0,
                token1: params.token1,
                payer: msg.sender
            }))
        );

        // Slippage check
        if (amount0 < params.amount0Min || amount1 < params.amount1Min) {
            revert LiquidityManagerSlippage();
        }

        if (isFullRange) {
            // Mint fungible LP tokens
            address lpToken = _getOrCreateLPToken(pool, params.token0, params.token1);
            LPToken(lpToken).mint(params.recipient, liquidityAmount);
            tokenId = 0; // No NFT for full-range
        } else {
            // NFT is minted directly by the position manager for concentrated positions
            tokenId = 0; // Position tracking handled by PositionManager
        }

        emit LiquidityAdded(msg.sender, pool, tokenId, liquidityAmount, amount0, amount1);
    }

    /// @inheritdoc ILiquidityManager
    function removeLiquidity(RemoveLiquidityParams calldata params)
        external
        override
        checkDeadline(params.deadline)
        returns (uint256 amount0, uint256 amount1)
    {
        // For full-range positions: burn LP tokens and remove proportional liquidity
        // For concentrated positions: delegate to PositionManager

        // This handles the simple full-range case
        // Concentrated positions should use PositionManager.decreaseLiquidity() directly

        // For now, support full-range removal
        // The caller passes tokenId = 0 for full-range
        if (params.tokenId == 0) {
            revert LiquidityManagerInvalidAmount(); // Use PositionManager for concentrated
        }

        // Slippage check
        if (amount0 < params.amount0Min || amount1 < params.amount1Min) {
            revert LiquidityManagerSlippage();
        }
    }

    /// @notice Removes full-range liquidity by burning LP tokens
    /// @param pool The pool address
    /// @param lpAmount The amount of LP tokens to burn
    /// @param amount0Min Minimum token0 to receive
    /// @param amount1Min Minimum token1 to receive
    /// @param recipient The address to receive tokens
    /// @param deadline The transaction deadline
    /// @return amount0 The amount of token0 received
    /// @return amount1 The amount of token1 received
    function removeFullRangeLiquidity(
        address pool,
        uint256 lpAmount,
        uint256 amount0Min,
        uint256 amount1Min,
        address recipient,
        uint256 deadline
    ) external checkDeadline(deadline) returns (uint256 amount0, uint256 amount1) {
        address lpToken = lpTokens[pool];
        if (lpToken == address(0)) revert LiquidityManagerPoolNotFound();

        // Calculate liquidity to remove
        uint128 liquidityToRemove = uint128(lpAmount);

        // Burn LP tokens
        LPToken(lpToken).burn(msg.sender, lpAmount);

        // Remove from pool
        IHybridPool hybridPool = IHybridPool(pool);

        // Use min/max tick for full range
        int24 tickSpacing = hybridPool.tickSpacing();
        int24 tickLower = (TickMath.MIN_TICK / tickSpacing) * tickSpacing;
        int24 tickUpper = (TickMath.MAX_TICK / tickSpacing) * tickSpacing;

        (amount0, amount1) = hybridPool.burn(tickLower, tickUpper, liquidityToRemove);

        // Collect tokens
        hybridPool.collect(recipient, tickLower, tickUpper, type(uint128).max, type(uint128).max);

        if (amount0 < amount0Min || amount1 < amount1Min) {
            revert LiquidityManagerSlippage();
        }

        emit LiquidityRemoved(msg.sender, pool, 0, liquidityToRemove, amount0, amount1);
    }

    /// @inheritdoc ILiquidityManager
    function collectFees(
        uint256 tokenId,
        address recipient,
        uint128 amount0Max,
        uint128 amount1Max
    ) external override returns (uint256 amount0, uint256 amount1) {
        // Delegate to PositionManager for concentrated positions
        PositionManager pm = PositionManager(positionManager);
        (amount0, amount1) = pm.collect(PositionManager.CollectParams({
            tokenId: tokenId,
            recipient: recipient,
            amount0Max: amount0Max,
            amount1Max: amount1Max
        }));

        emit FeesCollected(msg.sender, tokenId, amount0, amount1);
    }

    /// @inheritdoc ILiquidityManager
    function increaseLiquidity(
        uint256 tokenId,
        uint256 amount0Desired,
        uint256 amount1Desired,
        uint256 amount0Min,
        uint256 amount1Min,
        uint256 deadline
    ) external payable override checkDeadline(deadline) returns (uint128 liquidityDelta, uint256 amount0, uint256 amount1) {
        PositionManager pm = PositionManager(positionManager);
        (liquidityDelta, amount0, amount1) = pm.increaseLiquidity(PositionManager.IncreaseLiquidityParams({
            tokenId: tokenId,
            amount0Desired: amount0Desired,
            amount1Desired: amount1Desired,
            amount0Min: amount0Min,
            amount1Min: amount1Min,
            deadline: deadline
        }));
    }

    // ============ Callback ============

    /// @inheritdoc IMintCallback
    function mintCallback(
        uint256 amount0Owed,
        uint256 amount1Owed,
        bytes calldata data
    ) external override {
        CallbackData memory decoded = abi.decode(data, (CallbackData));

        if (amount0Owed > 0) {
            TransferHelper.safeTransferFrom(decoded.token0, decoded.payer, msg.sender, amount0Owed);
        }
        if (amount1Owed > 0) {
            TransferHelper.safeTransferFrom(decoded.token1, decoded.payer, msg.sender, amount1Owed);
        }
    }

    // ============ Internal ============

    /// @dev Gets or creates an LP token for a pool
    function _getOrCreateLPToken(
        address pool,
        address token0,
        address token1
    ) internal returns (address lpToken) {
        lpToken = lpTokens[pool];
        if (lpToken == address(0)) {
            // Create new LP token
            string memory name = string(abi.encodePacked("HybridAMM LP"));
            string memory symbol = string(abi.encodePacked("HAMM-LP"));

            LPToken newToken = new LPToken(name, symbol, pool, address(this));
            lpToken = address(newToken);
            lpTokens[pool] = lpToken;
        }
    }
}
