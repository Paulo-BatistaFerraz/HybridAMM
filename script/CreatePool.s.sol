// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Script.sol";
import "../src/periphery/PoolFactory.sol";
import "../src/pool/HybridPool.sol";
import "../src/curve/TickMath.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// @title CreatePoolScript
/// @notice Create a new pool with initial liquidity
/// @dev Creates a HybridPool for a token pair, initializes it at a given price,
///      and optionally seeds it with initial liquidity.
///
///      Environment variables:
///        PRIVATE_KEY       - Deployer private key
///        FACTORY           - PoolFactory address
///        TOKEN_A           - First token address
///        TOKEN_B           - Second token address
///        FEE               - Fee tier (100, 500, 3000, 10000)
///        ALPHA             - Curve alpha (WAD, default: 10e18)
///        THRESHOLD         - Curve threshold (WAD, default: 8e17)
///        INIT_SQRT_PRICE   - Initial sqrt price (Q64.96, default: 1:1)
///
///      Usage:
///        forge script script/CreatePool.s.sol:CreatePoolScript --rpc-url $RPC --broadcast
contract CreatePoolScript is Script {
    /// @dev Default 1:1 price: sqrt(1) * 2^96
    uint160 constant DEFAULT_SQRT_PRICE = 79228162514264337593543950336;

    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        // Required parameters
        address factoryAddr = vm.envAddress("FACTORY");
        address tokenA = vm.envAddress("TOKEN_A");
        address tokenB = vm.envAddress("TOKEN_B");
        uint24 fee = uint24(vm.envUint("FEE"));

        // Optional parameters with defaults
        uint256 alpha = vm.envOr("ALPHA", uint256(10e18));
        uint256 threshold = vm.envOr("THRESHOLD", uint256(8e17));
        uint160 initSqrtPrice = uint160(vm.envOr("INIT_SQRT_PRICE", uint256(DEFAULT_SQRT_PRICE)));

        console.log("Deployer:", deployer);
        console.log("Factory:", factoryAddr);
        console.log("Token A:", tokenA);
        console.log("Token B:", tokenB);
        console.log("Fee tier:", fee);
        console.log("Alpha:", alpha);
        console.log("Threshold:", threshold);

        PoolFactory factory = PoolFactory(factoryAddr);

        // Sort tokens
        (address token0, address token1) = tokenA < tokenB
            ? (tokenA, tokenB)
            : (tokenB, tokenA);

        console.log("Token0 (sorted):", token0);
        console.log("Token1 (sorted):", token1);

        vm.startBroadcast(deployerPrivateKey);

        // Step 1: Create pool
        address poolAddr = factory.createPool(token0, token1, fee, alpha, threshold);
        console.log("Pool created at:", poolAddr);

        // Step 2: Initialize pool at the desired price
        HybridPool pool = HybridPool(poolAddr);
        pool.initialize(initSqrtPrice);

        int24 initialTick = TickMath.getTickAtSqrtRatio(initSqrtPrice);
        console.log("Pool initialized at tick:", uint256(int256(initialTick)));

        // Step 3: Optionally increase oracle cardinality
        pool.increaseObservationCardinalityNext(100);
        console.log("Oracle cardinality set to 100");

        vm.stopBroadcast();

        // Summary
        console.log("");
        console.log("=== Pool Created ===");
        console.log("Pool address:", poolAddr);
        console.log("Token0:", token0);
        console.log("Token1:", token1);
        console.log("Fee:", fee);
        console.log("Tick spacing:", uint256(int256(factory.feeAmountTickSpacing(fee))));
        console.log("Initial sqrt price:", uint256(initSqrtPrice));
        console.log("Initial tick:", uint256(int256(initialTick)));
        console.log("");
        console.log("Next step: Add initial liquidity via LiquidityManager or direct mint");
    }
}
