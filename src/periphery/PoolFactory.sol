// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../interfaces/IPoolFactory.sol";
import "../pool/HybridPool.sol";

/// @title PoolFactory
/// @notice CREATE2 pool deployment factory with fee tier configuration
/// @dev Deploys HybridPool contracts deterministically. Prevents duplicate pools
///      for the same token pair and fee tier. Manages fee tier -> tick spacing mappings.
contract PoolFactory is IPoolFactory {
    /// @notice The factory owner
    address public override owner;

    /// @notice Pending owner for two-step transfer
    address public pendingOwner;

    /// @notice Default curve alpha for new pools
    uint256 public defaultAlpha = 10e18;

    /// @notice Default curve threshold for new pools
    uint256 public defaultThreshold = 8e17;

    /// @notice Mapping from fee amount to tick spacing
    mapping(uint24 => int24) public override feeAmountTickSpacing;

    /// @notice Mapping from token pair + fee to pool address
    /// @dev getPool[token0][token1][fee] = pool address
    mapping(address => mapping(address => mapping(uint24 => address))) public pools;

    /// @notice All created pools
    address[] public allPools;

    error PoolFactoryUnauthorized();
    error PoolFactoryTokensSame();
    error PoolFactoryTokenZero();
    error PoolFactoryPoolExists();
    error PoolFactoryFeeTierNotEnabled();
    error PoolFactoryInvalidFee();

    event OwnerChanged(address indexed oldOwner, address indexed newOwner);
    event OwnerProposed(address indexed newOwner);

    constructor() {
        owner = msg.sender;

        // Initialize default fee tiers
        feeAmountTickSpacing[100] = 1;      // 0.01% — stable pairs
        feeAmountTickSpacing[500] = 10;     // 0.05% — stable-ish pairs
        feeAmountTickSpacing[3000] = 60;    // 0.3%  — standard pairs
        feeAmountTickSpacing[10000] = 200;  // 1%    — exotic pairs

        emit FeeTierEnabled(100, 1);
        emit FeeTierEnabled(500, 10);
        emit FeeTierEnabled(3000, 60);
        emit FeeTierEnabled(10000, 200);
    }

    /// @inheritdoc IPoolFactory
    function createPool(
        address tokenA,
        address tokenB,
        uint24 fee,
        uint256 alpha,
        uint256 threshold
    ) external override returns (address pool) {
        if (tokenA == tokenB) revert PoolFactoryTokensSame();
        if (tokenA == address(0) || tokenB == address(0)) revert PoolFactoryTokenZero();

        // Sort tokens
        (address token0, address token1) = tokenA < tokenB
            ? (tokenA, tokenB)
            : (tokenB, tokenA);

        int24 tickSpacing = feeAmountTickSpacing[fee];
        if (tickSpacing == 0) revert PoolFactoryFeeTierNotEnabled();

        if (pools[token0][token1][fee] != address(0)) revert PoolFactoryPoolExists();

        // Use default parameters if zero is passed
        uint256 poolAlpha = alpha > 0 ? alpha : defaultAlpha;
        uint256 poolThreshold = threshold > 0 ? threshold : defaultThreshold;

        // Deploy pool using CREATE2
        pool = address(new HybridPool{salt: keccak256(abi.encode(token0, token1, fee))}(
            address(this),
            token0,
            token1,
            fee,
            tickSpacing,
            poolAlpha,
            poolThreshold
        ));

        // Register in both directions
        pools[token0][token1][fee] = pool;
        pools[token1][token0][fee] = pool;
        allPools.push(pool);

        emit PoolCreated(token0, token1, fee, tickSpacing, pool);
    }

    /// @inheritdoc IPoolFactory
    function getPool(
        address tokenA,
        address tokenB,
        uint24 fee
    ) external view override returns (address pool) {
        (address token0, address token1) = tokenA < tokenB
            ? (tokenA, tokenB)
            : (tokenB, tokenA);
        pool = pools[token0][token1][fee];
    }

    /// @inheritdoc IPoolFactory
    function enableFeeTier(uint24 fee, int24 tickSpacing) external override {
        if (msg.sender != owner) revert PoolFactoryUnauthorized();
        if (fee >= 1000000) revert PoolFactoryInvalidFee();
        if (tickSpacing <= 0 || tickSpacing > 16384) revert PoolFactoryInvalidFee();
        if (feeAmountTickSpacing[fee] != 0) revert PoolFactoryInvalidFee();

        feeAmountTickSpacing[fee] = tickSpacing;
        emit FeeTierEnabled(fee, tickSpacing);
    }

    /// @inheritdoc IPoolFactory
    function setDefaultCurveParams(uint256 alpha, uint256 threshold) external override {
        if (msg.sender != owner) revert PoolFactoryUnauthorized();
        defaultAlpha = alpha;
        defaultThreshold = threshold;
        emit DefaultCurveParamsUpdated(alpha, threshold);
    }

    /// @notice Returns the number of pools created
    /// @return count The total pool count
    function allPoolsLength() external view returns (uint256 count) {
        count = allPools.length;
    }

    /// @notice Proposes a new owner
    /// @param _pendingOwner The proposed new owner
    function proposeOwner(address _pendingOwner) external {
        if (msg.sender != owner) revert PoolFactoryUnauthorized();
        pendingOwner = _pendingOwner;
        emit OwnerProposed(_pendingOwner);
    }

    /// @notice Accepts the owner role
    function acceptOwnership() external {
        if (msg.sender != pendingOwner) revert PoolFactoryUnauthorized();
        address oldOwner = owner;
        owner = pendingOwner;
        pendingOwner = address(0);
        emit OwnerChanged(oldOwner, owner);
    }

    /// @notice Computes the deterministic pool address (without deploying)
    /// @param token0 The first token (sorted)
    /// @param token1 The second token (sorted)
    /// @param fee The fee tier
    /// @param alpha The curve alpha
    /// @param threshold The curve threshold
    /// @return predicted The predicted pool address
    function computePoolAddress(
        address token0,
        address token1,
        uint24 fee,
        uint256 alpha,
        uint256 threshold
    ) external view returns (address predicted) {
        int24 tickSpacing = feeAmountTickSpacing[fee];
        bytes32 salt = keccak256(abi.encode(token0, token1, fee));

        bytes memory bytecode = abi.encodePacked(
            type(HybridPool).creationCode,
            abi.encode(address(this), token0, token1, fee, tickSpacing, alpha, threshold)
        );

        bytes32 hash = keccak256(
            abi.encodePacked(bytes1(0xff), address(this), salt, keccak256(bytecode))
        );

        predicted = address(uint160(uint256(hash)));
    }
}
