// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import "@openzeppelin/contracts/token/ERC721/extensions/ERC721Enumerable.sol";
import "../interfaces/IHybridPool.sol";
import "../interfaces/ISwapCallback.sol";
import "../libraries/TransferHelper.sol";
import "../libraries/LiquidityMath.sol";
import "../curve/TickMath.sol";

/// @title PositionManager
/// @notice ERC-721 NFT representing concentrated liquidity positions
/// @dev Each NFT holds the owner's position data: pool, tick range, liquidity, and accumulated fees.
///      Supports minting, increasing/decreasing liquidity, and fee collection.
contract PositionManager is ERC721Enumerable, IMintCallback {
    /// @notice Position data stored for each NFT
    struct Position {
        /// @dev The pool address
        address pool;
        /// @dev Token0 address
        address token0;
        /// @dev Token1 address
        address token1;
        /// @dev The fee tier
        uint24 fee;
        /// @dev The lower tick boundary
        int24 tickLower;
        /// @dev The upper tick boundary
        int24 tickUpper;
        /// @dev The amount of liquidity
        uint128 liquidity;
        /// @dev Fee growth checkpoint for token0
        uint256 feeGrowthInside0LastX128;
        /// @dev Fee growth checkpoint for token1
        uint256 feeGrowthInside1LastX128;
        /// @dev Uncollected token0 fees
        uint128 tokensOwed0;
        /// @dev Uncollected token1 fees
        uint128 tokensOwed1;
    }

    /// @notice Parameters for minting a new position
    struct MintParams {
        address pool;
        address token0;
        address token1;
        uint24 fee;
        int24 tickLower;
        int24 tickUpper;
        uint256 amount0Desired;
        uint256 amount1Desired;
        uint256 amount0Min;
        uint256 amount1Min;
        address recipient;
        uint256 deadline;
    }

    /// @notice Parameters for increasing liquidity
    struct IncreaseLiquidityParams {
        uint256 tokenId;
        uint256 amount0Desired;
        uint256 amount1Desired;
        uint256 amount0Min;
        uint256 amount1Min;
        uint256 deadline;
    }

    /// @notice Parameters for decreasing liquidity
    struct DecreaseLiquidityParams {
        uint256 tokenId;
        uint128 liquidity;
        uint256 amount0Min;
        uint256 amount1Min;
        uint256 deadline;
    }

    /// @notice Parameters for collecting fees
    struct CollectParams {
        uint256 tokenId;
        address recipient;
        uint128 amount0Max;
        uint128 amount1Max;
    }

    /// @notice The next token ID to be minted
    uint256 private _nextTokenId = 1;

    /// @notice Mapping from token ID to position data
    mapping(uint256 => Position) private _positions;

    /// @notice The pool factory address
    address public immutable factoryAddr;

    error PositionManagerExpired();
    error PositionManagerSlippage();
    error PositionManagerUnauthorized();
    error PositionManagerInvalidPool();
    error PositionManagerNoLiquidity();

    event PositionMinted(uint256 indexed tokenId, address indexed pool, int24 tickLower, int24 tickUpper, uint128 liquidity);
    event LiquidityIncreased(uint256 indexed tokenId, uint128 liquidity, uint256 amount0, uint256 amount1);
    event LiquidityDecreased(uint256 indexed tokenId, uint128 liquidity, uint256 amount0, uint256 amount1);
    event FeesCollected(uint256 indexed tokenId, address recipient, uint256 amount0, uint256 amount1);

    modifier checkDeadline(uint256 deadline) {
        if (block.timestamp > deadline) revert PositionManagerExpired();
        _;
    }

    constructor(address _factory) ERC721("HybridAMM Position", "HAMM-POS") {
        factoryAddr = _factory;
    }

    /// @notice Returns the position data for a given token ID
    /// @param tokenId The NFT token ID
    /// @return position The position data
    function getPosition(uint256 tokenId) external view returns (Position memory position) {
        position = _positions[tokenId];
    }

    /// @notice Mints a new concentrated liquidity position NFT
    /// @param params The mint parameters
    /// @return tokenId The minted NFT token ID
    /// @return liquidity The amount of liquidity for the position
    /// @return amount0 The amount of token0 deposited
    /// @return amount1 The amount of token1 deposited
    function mint(MintParams calldata params)
        external
        payable
        checkDeadline(params.deadline)
        returns (uint256 tokenId, uint128 liquidity, uint256 amount0, uint256 amount1)
    {
        IHybridPool pool = IHybridPool(params.pool);

        // Compute optimal liquidity from desired amounts
        (uint160 sqrtPriceX96,,,,,,) = pool.slot0();
        uint160 sqrtRatioAX96 = TickMath.getSqrtRatioAtTick(params.tickLower);
        uint160 sqrtRatioBX96 = TickMath.getSqrtRatioAtTick(params.tickUpper);

        liquidity = LiquidityMath.getLiquidityForAmounts(
            sqrtPriceX96,
            sqrtRatioAX96,
            sqrtRatioBX96,
            params.amount0Desired,
            params.amount1Desired
        );

        if (liquidity == 0) revert PositionManagerNoLiquidity();

        // Mint liquidity in the pool (triggers mintCallback)
        (amount0, amount1) = pool.mint(
            address(this),
            params.tickLower,
            params.tickUpper,
            liquidity,
            abi.encode(MintCallbackData({
                token0: params.token0,
                token1: params.token1,
                payer: msg.sender
            }))
        );

        // Slippage check
        if (amount0 < params.amount0Min || amount1 < params.amount1Min) {
            revert PositionManagerSlippage();
        }

        // Mint NFT
        tokenId = _nextTokenId++;
        _mint(params.recipient, tokenId);

        _positions[tokenId] = Position({
            pool: params.pool,
            token0: params.token0,
            token1: params.token1,
            fee: params.fee,
            tickLower: params.tickLower,
            tickUpper: params.tickUpper,
            liquidity: liquidity,
            feeGrowthInside0LastX128: 0,
            feeGrowthInside1LastX128: 0,
            tokensOwed0: 0,
            tokensOwed1: 0
        });

        emit PositionMinted(tokenId, params.pool, params.tickLower, params.tickUpper, liquidity);
    }

    /// @notice Increases liquidity in an existing position
    /// @param params The increase parameters
    /// @return liquidity The new liquidity delta
    /// @return amount0 The amount of token0 added
    /// @return amount1 The amount of token1 added
    function increaseLiquidity(IncreaseLiquidityParams calldata params)
        external
        payable
        checkDeadline(params.deadline)
        returns (uint128 liquidity, uint256 amount0, uint256 amount1)
    {
        Position storage position = _positions[params.tokenId];
        if (position.pool == address(0)) revert PositionManagerInvalidPool();

        IHybridPool pool = IHybridPool(position.pool);

        (uint160 sqrtPriceX96,,,,,,) = pool.slot0();
        uint160 sqrtRatioAX96 = TickMath.getSqrtRatioAtTick(position.tickLower);
        uint160 sqrtRatioBX96 = TickMath.getSqrtRatioAtTick(position.tickUpper);

        liquidity = LiquidityMath.getLiquidityForAmounts(
            sqrtPriceX96,
            sqrtRatioAX96,
            sqrtRatioBX96,
            params.amount0Desired,
            params.amount1Desired
        );

        if (liquidity == 0) revert PositionManagerNoLiquidity();

        (amount0, amount1) = pool.mint(
            address(this),
            position.tickLower,
            position.tickUpper,
            liquidity,
            abi.encode(MintCallbackData({
                token0: position.token0,
                token1: position.token1,
                payer: msg.sender
            }))
        );

        if (amount0 < params.amount0Min || amount1 < params.amount1Min) {
            revert PositionManagerSlippage();
        }

        position.liquidity += liquidity;

        emit LiquidityIncreased(params.tokenId, liquidity, amount0, amount1);
    }

    /// @notice Decreases liquidity in an existing position
    /// @param params The decrease parameters
    /// @return amount0 The amount of token0 owed
    /// @return amount1 The amount of token1 owed
    function decreaseLiquidity(DecreaseLiquidityParams calldata params)
        external
        checkDeadline(params.deadline)
        returns (uint256 amount0, uint256 amount1)
    {
        if (!_isApprovedOrOwner(msg.sender, params.tokenId)) revert PositionManagerUnauthorized();

        Position storage position = _positions[params.tokenId];
        if (params.liquidity > position.liquidity) revert PositionManagerNoLiquidity();

        IHybridPool pool = IHybridPool(position.pool);

        (amount0, amount1) = pool.burn(position.tickLower, position.tickUpper, params.liquidity);

        if (amount0 < params.amount0Min || amount1 < params.amount1Min) {
            revert PositionManagerSlippage();
        }

        position.liquidity -= params.liquidity;
        position.tokensOwed0 += uint128(amount0);
        position.tokensOwed1 += uint128(amount1);

        emit LiquidityDecreased(params.tokenId, params.liquidity, amount0, amount1);
    }

    /// @notice Collects accumulated fees and withdrawn tokens
    /// @param params The collection parameters
    /// @return amount0 The amount of token0 collected
    /// @return amount1 The amount of token1 collected
    function collect(CollectParams calldata params)
        external
        returns (uint256 amount0, uint256 amount1)
    {
        if (!_isApprovedOrOwner(msg.sender, params.tokenId)) revert PositionManagerUnauthorized();

        Position storage position = _positions[params.tokenId];
        IHybridPool pool = IHybridPool(position.pool);

        // Trigger a zero-liquidity burn to update fee growth
        pool.burn(position.tickLower, position.tickUpper, 0);

        // Collect from pool
        (uint128 collected0, uint128 collected1) = pool.collect(
            params.recipient,
            position.tickLower,
            position.tickUpper,
            params.amount0Max,
            params.amount1Max
        );

        amount0 = collected0;
        amount1 = collected1;

        // Update position
        if (collected0 > 0 && position.tokensOwed0 >= collected0) {
            position.tokensOwed0 -= collected0;
        }
        if (collected1 > 0 && position.tokensOwed1 >= collected1) {
            position.tokensOwed1 -= collected1;
        }

        emit FeesCollected(params.tokenId, params.recipient, amount0, amount1);
    }

    /// @notice Burns a position NFT (only if liquidity is zero)
    /// @param tokenId The token ID to burn
    function burnPosition(uint256 tokenId) external {
        if (!_isApprovedOrOwner(msg.sender, tokenId)) revert PositionManagerUnauthorized();

        Position storage position = _positions[tokenId];
        if (position.liquidity != 0) revert PositionManagerNoLiquidity();
        if (position.tokensOwed0 != 0 || position.tokensOwed1 != 0) revert PositionManagerNoLiquidity();

        delete _positions[tokenId];
        _burn(tokenId);
    }

    // ============ Callback ============

    struct MintCallbackData {
        address token0;
        address token1;
        address payer;
    }

    /// @inheritdoc IMintCallback
    function mintCallback(
        uint256 amount0Owed,
        uint256 amount1Owed,
        bytes calldata data
    ) external override {
        MintCallbackData memory decoded = abi.decode(data, (MintCallbackData));

        if (amount0Owed > 0) {
            TransferHelper.safeTransferFrom(decoded.token0, decoded.payer, msg.sender, amount0Owed);
        }
        if (amount1Owed > 0) {
            TransferHelper.safeTransferFrom(decoded.token1, decoded.payer, msg.sender, amount1Owed);
        }
    }

    // ============ Internal ============

    function _isApprovedOrOwner(address spender, uint256 tokenId) internal view returns (bool) {
        address owner = ownerOf(tokenId);
        return (spender == owner || isApprovedForAll(owner, spender) || getApproved(tokenId) == spender);
    }
}
