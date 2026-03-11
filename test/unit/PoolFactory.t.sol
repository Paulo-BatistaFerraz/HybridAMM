// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../../src/periphery/PoolFactory.sol";
import "../mocks/MockERC20.sol";

contract PoolFactoryTest is Test {
    PoolFactory public factory;
    MockERC20 public tokenA;
    MockERC20 public tokenB;
    MockERC20 public tokenC;

    function setUp() public {
        factory = new PoolFactory();
        tokenA = new MockERC20("Token A", "TKA", 18);
        tokenB = new MockERC20("Token B", "TKB", 18);
        tokenC = new MockERC20("Token C", "TKC", 18);
    }

    function test_createPool_deploysPool() public {
        address pool = factory.createPool(address(tokenA), address(tokenB), 3000, 10e18, 8e17);
        assertFalse(pool == address(0), "Pool should be deployed");
    }

    function test_createPool_registersInMapping() public {
        address pool = factory.createPool(address(tokenA), address(tokenB), 3000, 10e18, 8e17);
        address found = factory.getPool(address(tokenA), address(tokenB), 3000);
        assertEq(pool, found);
    }

    function test_createPool_worksReversedTokenOrder() public {
        address pool = factory.createPool(address(tokenB), address(tokenA), 3000, 10e18, 8e17);
        address found = factory.getPool(address(tokenA), address(tokenB), 3000);
        assertEq(pool, found);
    }

    function test_createPool_revertsDuplicate() public {
        factory.createPool(address(tokenA), address(tokenB), 3000, 10e18, 8e17);
        vm.expectRevert(PoolFactory.PoolFactoryPoolExists.selector);
        factory.createPool(address(tokenA), address(tokenB), 3000, 10e18, 8e17);
    }

    function test_createPool_differentFeesDifferentPools() public {
        address pool1 = factory.createPool(address(tokenA), address(tokenB), 3000, 10e18, 8e17);
        address pool2 = factory.createPool(address(tokenA), address(tokenB), 500, 10e18, 8e17);
        assertFalse(pool1 == pool2, "Different fees should create different pools");
    }

    function test_createPool_revertsSameToken() public {
        vm.expectRevert(PoolFactory.PoolFactoryTokensSame.selector);
        factory.createPool(address(tokenA), address(tokenA), 3000, 10e18, 8e17);
    }

    function test_createPool_revertsZeroAddress() public {
        vm.expectRevert(PoolFactory.PoolFactoryTokenZero.selector);
        factory.createPool(address(0), address(tokenB), 3000, 10e18, 8e17);
    }

    function test_createPool_revertsInvalidFeeTier() public {
        vm.expectRevert(PoolFactory.PoolFactoryFeeTierNotEnabled.selector);
        factory.createPool(address(tokenA), address(tokenB), 999, 10e18, 8e17);
    }

    function test_enableFeeTier() public {
        factory.enableFeeTier(2000, 20);
        assertEq(factory.feeAmountTickSpacing(2000), 20);
    }

    function test_enableFeeTier_revertsUnauthorized() public {
        vm.prank(address(0xdead));
        vm.expectRevert(PoolFactory.PoolFactoryUnauthorized.selector);
        factory.enableFeeTier(2000, 20);
    }

    function test_defaultFeeTiers() public view {
        assertEq(factory.feeAmountTickSpacing(100), 1);
        assertEq(factory.feeAmountTickSpacing(500), 10);
        assertEq(factory.feeAmountTickSpacing(3000), 60);
        assertEq(factory.feeAmountTickSpacing(10000), 200);
    }

    function test_allPoolsLength() public {
        factory.createPool(address(tokenA), address(tokenB), 3000, 10e18, 8e17);
        factory.createPool(address(tokenA), address(tokenC), 3000, 10e18, 8e17);
        assertEq(factory.allPoolsLength(), 2);
    }

    function test_setDefaultCurveParams() public {
        factory.setDefaultCurveParams(20e18, 7e17);
        assertEq(factory.defaultAlpha(), 20e18);
        assertEq(factory.defaultThreshold(), 7e17);
    }

    function test_ownershipTransfer() public {
        factory.proposeOwner(address(0xBEEF));
        vm.prank(address(0xBEEF));
        factory.acceptOwnership();
        assertEq(factory.owner(), address(0xBEEF));
    }
}
