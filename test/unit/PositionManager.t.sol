// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../../src/liquidity/PositionManager.sol";

contract PositionManagerTest is Test {
    PositionManager public pm;

    function setUp() public {
        pm = new PositionManager(address(0x1234));
    }

    function test_constructor_setsFactory() public view {
        assertEq(pm.factoryAddr(), address(0x1234));
    }

    function test_name() public view {
        assertEq(pm.name(), "HybridAMM Position");
    }

    function test_symbol() public view {
        assertEq(pm.symbol(), "HAMM-POS");
    }
}
