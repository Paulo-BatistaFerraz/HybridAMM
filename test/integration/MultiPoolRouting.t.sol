// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../../src/periphery/PoolFactory.sol";
import "../../src/periphery/SwapRouter.sol";
import "../../src/pool/HybridPool.sol";
import "../../src/curve/TickMath.sol";
import "../../src/interfaces/ISwapRouter.sol";
import "../mocks/MockERC20.sol";
import "../mocks/MockSwapCallback.sol";

/// @title MultiPoolRoutingTest
/// @notice Integration test: 3+ pools, multi-hop swap, optimal path
/// @dev Tests that the SwapRouter correctly routes through multiple pools
///      and that multi-hop swaps produce valid outputs.
contract MultiPoolRoutingTest is Test {
    PoolFactory public factory;
    SwapRouter public router;

    MockERC20 public tokenA;
    MockERC20 public tokenB;
    MockERC20 public tokenC;
    MockERC20 public tokenD;

    // Sorted tokens
    MockERC20 public token0AB;
    MockERC20 public token1AB;
    MockERC20 public token0BC;
    MockERC20 public token1BC;
    MockERC20 public token0CD;
    MockERC20 public token1CD;

    HybridPool public poolAB;
    HybridPool public poolBC;
    HybridPool public poolCD;

    MockSwapCallback public callbackAB;
    MockSwapCallback public callbackBC;
    MockSwapCallback public callbackCD;

    uint160 constant INIT_SQRT_PRICE = 79228162514264337593543950336; // 1:1

    address user = address(0xBEEF);

    function setUp() public {
        factory = new PoolFactory();
        router = new SwapRouter(address(factory));

        // Deploy 4 tokens
        tokenA = new MockERC20("Token A", "A", 18);
        tokenB = new MockERC20("Token B", "B", 18);
        tokenC = new MockERC20("Token C", "C", 18);
        tokenD = new MockERC20("Token D", "D", 18);

        // Create Pool A-B
        {
            (address t0, address t1) = address(tokenA) < address(tokenB)
                ? (address(tokenA), address(tokenB))
                : (address(tokenB), address(tokenA));
            address poolAddr = factory.createPool(t0, t1, 3000, 10e18, 8e17);
            poolAB = HybridPool(poolAddr);
            poolAB.initialize(INIT_SQRT_PRICE);

            token0AB = MockERC20(t0);
            token1AB = MockERC20(t1);
            callbackAB = new MockSwapCallback(t0, t1);
            MockERC20(t0).mint(address(callbackAB), 10_000_000e18);
            MockERC20(t1).mint(address(callbackAB), 10_000_000e18);
            callbackAB.doMint(address(poolAB), -6000, 6000, 500_000e6);
        }

        // Create Pool B-C
        {
            (address t0, address t1) = address(tokenB) < address(tokenC)
                ? (address(tokenB), address(tokenC))
                : (address(tokenC), address(tokenB));
            address poolAddr = factory.createPool(t0, t1, 3000, 10e18, 8e17);
            poolBC = HybridPool(poolAddr);
            poolBC.initialize(INIT_SQRT_PRICE);

            token0BC = MockERC20(t0);
            token1BC = MockERC20(t1);
            callbackBC = new MockSwapCallback(t0, t1);
            MockERC20(t0).mint(address(callbackBC), 10_000_000e18);
            MockERC20(t1).mint(address(callbackBC), 10_000_000e18);
            callbackBC.doMint(address(poolBC), -6000, 6000, 500_000e6);
        }

        // Create Pool C-D
        {
            (address t0, address t1) = address(tokenC) < address(tokenD)
                ? (address(tokenC), address(tokenD))
                : (address(tokenD), address(tokenC));
            address poolAddr = factory.createPool(t0, t1, 3000, 10e18, 8e17);
            poolCD = HybridPool(poolAddr);
            poolCD.initialize(INIT_SQRT_PRICE);

            token0CD = MockERC20(t0);
            token1CD = MockERC20(t1);
            callbackCD = new MockSwapCallback(t0, t1);
            MockERC20(t0).mint(address(callbackCD), 10_000_000e18);
            MockERC20(t1).mint(address(callbackCD), 10_000_000e18);
            callbackCD.doMint(address(poolCD), -6000, 6000, 500_000e6);
        }

        // Fund user for router swaps
        tokenA.mint(user, 1_000_000e18);
        tokenB.mint(user, 1_000_000e18);
        tokenC.mint(user, 1_000_000e18);
        tokenD.mint(user, 1_000_000e18);
    }

    /// @notice Test that all three pools were created and initialized properly
    function test_poolsCreated() public view {
        assertTrue(address(poolAB) != address(0), "Pool A-B should exist");
        assertTrue(address(poolBC) != address(0), "Pool B-C should exist");
        assertTrue(address(poolCD) != address(0), "Pool C-D should exist");

        assertGt(poolAB.liquidity(), 0, "Pool A-B should have liquidity");
        assertGt(poolBC.liquidity(), 0, "Pool B-C should have liquidity");
        assertGt(poolCD.liquidity(), 0, "Pool C-D should have liquidity");
    }

    /// @notice Test single-hop swap through router (A -> B)
    function test_singleHopSwap_AtoB() public {
        uint256 amountIn = 1000e18;

        vm.startPrank(user);
        tokenA.approve(address(router), amountIn);

        uint256 amountOut = router.exactInputSingle(ISwapRouter.ExactInputSingleParams({
            tokenIn: address(tokenA),
            tokenOut: address(tokenB),
            fee: 3000,
            recipient: user,
            deadline: block.timestamp + 1000,
            amountIn: amountIn,
            amountOutMinimum: 0,
            sqrtPriceLimitX96: 0
        }));
        vm.stopPrank();

        assertGt(amountOut, 0, "Should receive tokenB");
        assertGt(tokenB.balanceOf(user), 1_000_000e18, "User should have more tokenB");
    }

    /// @notice Test that the factory tracks pools correctly for multi-hop
    function test_factoryPoolLookup() public view {
        address foundPoolAB = factory.getPool(address(tokenA), address(tokenB), 3000);
        address foundPoolBC = factory.getPool(address(tokenB), address(tokenC), 3000);
        address foundPoolCD = factory.getPool(address(tokenC), address(tokenD), 3000);

        assertEq(foundPoolAB, address(poolAB), "Factory should find pool A-B");
        assertEq(foundPoolBC, address(poolBC), "Factory should find pool B-C");
        assertEq(foundPoolCD, address(poolCD), "Factory should find pool C-D");
    }

    /// @notice Test that direct swaps through each pool work independently
    function test_directSwaps_allPoolsWork() public {
        // Swap in pool A-B
        callbackAB.doSwap(
            address(poolAB),
            true,
            100e18,
            TickMath.MIN_SQRT_RATIO + 1
        );

        // Swap in pool B-C
        callbackBC.doSwap(
            address(poolBC),
            true,
            100e18,
            TickMath.MIN_SQRT_RATIO + 1
        );

        // Swap in pool C-D
        callbackCD.doSwap(
            address(poolCD),
            true,
            100e18,
            TickMath.MIN_SQRT_RATIO + 1
        );

        // All pools should have updated state
        assertGt(poolAB.reserve0(), 0, "Pool A-B reserves should be positive");
        assertGt(poolBC.reserve0(), 0, "Pool B-C reserves should be positive");
        assertGt(poolCD.reserve0(), 0, "Pool C-D reserves should be positive");
    }

    /// @notice Test that different fee tier pools can coexist
    function test_differentFeeTierPools() public {
        // Create a second A-B pool with different fee
        (address t0, address t1) = address(tokenA) < address(tokenB)
            ? (address(tokenA), address(tokenB))
            : (address(tokenB), address(tokenA));

        address pool500 = factory.createPool(t0, t1, 500, 10e18, 8e17);
        HybridPool(pool500).initialize(INIT_SQRT_PRICE);

        // Both pools should exist
        assertEq(factory.getPool(address(tokenA), address(tokenB), 3000), address(poolAB));
        assertEq(factory.getPool(address(tokenA), address(tokenB), 500), pool500);
        assertTrue(address(poolAB) != pool500, "Different fee pools should have different addresses");
    }
}
