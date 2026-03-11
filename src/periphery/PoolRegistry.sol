// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title PoolRegistry
/// @notice Registry of all deployed pools for frontend discovery
/// @dev Maintains indexed lists of pools by token, enabling efficient lookups.
contract PoolRegistry {
    struct PoolInfo {
        address pool;
        address token0;
        address token1;
        uint24 fee;
        uint256 registeredAt;
    }

    /// @notice The factory authorized to register pools
    address public immutable factory;

    /// @notice All registered pools
    PoolInfo[] public allPools;

    /// @notice Pools indexed by token
    mapping(address => address[]) public poolsByToken;

    /// @notice Pool lookup by pair and fee
    mapping(address => mapping(address => mapping(uint24 => address))) public poolByPair;

    /// @notice Whether a pool address is registered
    mapping(address => bool) public isRegistered;

    error PoolRegistryUnauthorized();
    error PoolRegistryAlreadyRegistered();

    event PoolRegistered(address indexed pool, address indexed token0, address indexed token1, uint24 fee);

    constructor(address _factory) {
        factory = _factory;
    }

    /// @notice Registers a new pool
    /// @param pool The pool address
    /// @param token0 Token0 address
    /// @param token1 Token1 address
    /// @param fee The fee tier
    function registerPool(
        address pool,
        address token0,
        address token1,
        uint24 fee
    ) external {
        if (msg.sender != factory) revert PoolRegistryUnauthorized();
        if (isRegistered[pool]) revert PoolRegistryAlreadyRegistered();

        allPools.push(PoolInfo({
            pool: pool,
            token0: token0,
            token1: token1,
            fee: fee,
            registeredAt: block.timestamp
        }));

        poolsByToken[token0].push(pool);
        poolsByToken[token1].push(pool);
        poolByPair[token0][token1][fee] = pool;
        poolByPair[token1][token0][fee] = pool;
        isRegistered[pool] = true;

        emit PoolRegistered(pool, token0, token1, fee);
    }

    /// @notice Returns all registered pools
    /// @return pools Array of pool info
    function getAllPools() external view returns (PoolInfo[] memory pools) {
        return allPools;
    }

    /// @notice Returns all pools that include a given token
    /// @param token The token address
    /// @return pools Array of pool addresses
    function getPoolsByToken(address token) external view returns (address[] memory pools) {
        return poolsByToken[token];
    }

    /// @notice Returns the pool for a given pair and fee
    /// @param token0 First token
    /// @param token1 Second token
    /// @param fee The fee tier
    /// @return pool The pool address (or address(0) if not found)
    function getPoolByPair(
        address token0,
        address token1,
        uint24 fee
    ) external view returns (address pool) {
        return poolByPair[token0][token1][fee];
    }

    /// @notice Returns the number of registered pools
    /// @return count The total number of pools
    function poolCount() external view returns (uint256 count) {
        return allPools.length;
    }
}
