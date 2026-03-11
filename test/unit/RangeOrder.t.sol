// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../../src/liquidity/RangeOrder.sol";

contract RangeOrderTest is Test {
    RangeOrder public rangeOrder;

    function setUp() public {
        rangeOrder = new RangeOrder();
    }

    function test_nextOrderId_startsAtOne() public view {
        assertEq(rangeOrder.nextOrderId(), 1);
    }

    function test_getUserOrders_emptyInitially() public view {
        uint256[] memory orders = rangeOrder.getUserOrders(address(this));
        assertEq(orders.length, 0);
    }
}
