// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../../src/oracle/TWAPOracle.sol";

contract TWAPOracleTest is Test {
    TWAPOracle public oracle;
    address constant POOL = address(0x1234);

    function setUp() public {
        oracle = new TWAPOracle(POOL);
        vm.prank(POOL);
        oracle.initialize(uint32(block.timestamp));
    }

    function test_initialize_setsCardinality() public view {
        assertEq(oracle.observationCardinality(), 1);
        assertEq(oracle.observationCardinalityNext(), 1);
    }

    function test_write_updatesIndex() public {
        vm.warp(block.timestamp + 12);
        vm.prank(POOL);
        (uint16 idx, uint16 card) = oracle.write(100, 1000e6);
        assertEq(idx, 0); // Wraps in ring buffer of size 1
        assertEq(card, 1);
    }

    function test_write_revertsUnauthorized() public {
        vm.expectRevert(TWAPOracle.TWAPOracleUnauthorized.selector);
        oracle.write(100, 1000e6);
    }

    function test_increaseCardinality() public {
        oracle.increaseObservationCardinalityNext(100);
        assertEq(oracle.observationCardinalityNext(), 100);
    }

    function test_increaseCardinality_noDecrease() public {
        oracle.increaseObservationCardinalityNext(100);
        oracle.increaseObservationCardinalityNext(50); // Should not decrease
        assertEq(oracle.observationCardinalityNext(), 100);
    }

    function test_getLatestObservation() public view {
        (uint32 ts,,, bool init) = oracle.getLatestObservation();
        assertGt(ts, 0);
        assertTrue(init);
    }

    function test_multipleWrites() public {
        oracle.increaseObservationCardinalityNext(10);

        for (uint256 i = 1; i <= 5; i++) {
            vm.warp(block.timestamp + 12);
            vm.prank(POOL);
            oracle.write(int24(int256(i * 10)), 1000e6);
        }

        assertEq(oracle.observationIndex(), 5);
    }
}
