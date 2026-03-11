// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../../src/pool/HybridPool.sol";
import "../../src/periphery/PoolFactory.sol";
import "../../src/curve/TickMath.sol";
import "../mocks/MockERC20.sol";
import "../mocks/MockSwapCallback.sol";

contract HybridPoolTest is Test {
    HybridPool public pool;
    MockERC20 public token0;
    MockERC20 public token1;
    MockSwapCallback public callback;
    PoolFactory public factory;

    uint256 constant WAD = 1e18;
    uint160 constant INIT_SQRT_PRICE = 79228162514264337593543950336; // 1:1 price

    function setUp() public {
        factory = new PoolFactory();

        MockERC20 tokenA = new MockERC20("Token A", "TKA", 18);
        MockERC20 tokenB = new MockERC20("Token B", "TKB", 18);

        // Sort tokens
        if (address(tokenA) < address(tokenB)) {
            token0 = tokenA;
            token1 = tokenB;
        } else {
            token0 = tokenB;
            token1 = tokenA;
        }

        address poolAddr = factory.createPool(address(token0), address(token1), 3000, 10e18, 8e17);
        pool = HybridPool(poolAddr);

        callback = new MockSwapCallback(address(token0), address(token1));

        // Fund callback with tokens
        token0.mint(address(callback), 1_000_000e18);
        token1.mint(address(callback), 1_000_000e18);

        // Initialize pool
        pool.initialize(INIT_SQRT_PRICE);
    }

    function test_initialize_setsState() public view {
        (uint160 sqrtPriceX96, int24 tick,,,,,bool unlocked) = pool.slot0();
        assertEq(sqrtPriceX96, INIT_SQRT_PRICE);
        assertTrue(unlocked);
        assertEq(tick, 0); // tick 0 at 1:1 price
    }

    function test_initialize_revertsOnDouble() public {
        vm.expectRevert(HybridPool.PoolAlreadyInitialized.selector);
        pool.initialize(INIT_SQRT_PRICE);
    }

    function test_immutables_setCorrectly() public view {
        assertEq(pool.token0(), address(token0));
        assertEq(pool.token1(), address(token1));
        assertEq(pool.fee(), 3000);
        assertEq(pool.tickSpacing(), 60);
        assertEq(pool.factory(), address(factory));
    }

    function test_mint_addsLiquidity() public {
        int24 tickLower = -120;
        int24 tickUpper = 120;
        uint128 amount = 1000e6;

        (uint256 amount0, uint256 amount1) = callback.doMint(address(pool), tickLower, tickUpper, amount);
        assertGt(amount0 + amount1, 0, "Should require some tokens");
        assertEq(pool.liquidity(), amount, "Active liquidity should equal minted amount");
    }

    function test_mint_revertsOnZeroAmount() public {
        vm.expectRevert(HybridPool.PoolInvalidAmount.selector);
        callback.doMint(address(pool), -120, 120, 0);
    }

    function test_mint_revertsOnInvalidTickRange() public {
        vm.expectRevert(HybridPool.PoolInvalidTickRange.selector);
        callback.doMint(address(pool), 120, -120, 1000e6);
    }

    function test_swap_revertsBeforeInit() public {
        // Create a new uninitialized pool
        MockERC20 t0 = new MockERC20("T0", "T0", 18);
        MockERC20 t1 = new MockERC20("T1", "T1", 18);
        address p;
        if (address(t0) < address(t1)) {
            p = factory.createPool(address(t0), address(t1), 500, 10e18, 8e17);
        } else {
            p = factory.createPool(address(t1), address(t0), 500, 10e18, 8e17);
        }

        MockSwapCallback cb = new MockSwapCallback(address(t0), address(t1));
        t0.mint(address(cb), 1e18);
        t1.mint(address(cb), 1e18);

        vm.expectRevert();
        cb.doSwap(p, true, 1e18, TickMath.MIN_SQRT_RATIO + 1);
    }

    function test_setFeeProtocol_onlyFactory() public {
        vm.prank(address(factory));
        pool.setFeeProtocol(10);
        (,,,,,uint8 feeProtocol,) = pool.slot0();
        assertEq(feeProtocol, 10);
    }

    function test_setFeeProtocol_revertsUnauthorized() public {
        vm.expectRevert(HybridPool.PoolUnauthorized.selector);
        pool.setFeeProtocol(10);
    }

    function test_increaseObservationCardinality() public {
        pool.increaseObservationCardinalityNext(100);
        (,,,,uint16 cardinalityNext,,) = pool.slot0();
        assertEq(cardinalityNext, 100);
    }
}
