// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../../src/governance/EmergencyBrake.sol";

contract EmergencyBrakeTest is Test {
    EmergencyBrake public brake;
    address guardian = address(0x1);
    address factoryOwner = address(0x2);
    address pool = address(0x3);

    function setUp() public {
        brake = new EmergencyBrake(guardian, factoryOwner);
    }

    function test_pause_byGuardian() public {
        vm.prank(guardian);
        brake.pause(pool);
        assertTrue(brake.isPaused(pool));
    }

    function test_pause_byOwner() public {
        vm.prank(factoryOwner);
        brake.pause(pool);
        assertTrue(brake.isPaused(pool));
    }

    function test_pause_revertsUnauthorized() public {
        vm.expectRevert(EmergencyBrake.EmergencyBrakeUnauthorized.selector);
        brake.pause(pool);
    }

    function test_unpause() public {
        vm.prank(guardian);
        brake.pause(pool);
        vm.prank(guardian);
        brake.unpause(pool);
        assertFalse(brake.isPaused(pool));
    }

    function test_unpause_revertsNotPaused() public {
        vm.prank(guardian);
        vm.expectRevert(EmergencyBrake.EmergencyBrakeNotPaused.selector);
        brake.unpause(pool);
    }

    function test_pauseAll() public {
        vm.prank(guardian);
        brake.pauseAll();
        assertTrue(brake.globalPause());
    }

    function test_isEffectivelyPaused_globalPause() public {
        vm.prank(guardian);
        brake.pauseAll();
        assertTrue(brake.isEffectivelyPaused(pool));
    }

    function test_autoUnpause_afterMaxDuration() public {
        vm.prank(guardian);
        brake.pause(pool);
        vm.warp(block.timestamp + 8 days); // Past default 7-day max
        assertFalse(brake.isEffectivelyPaused(pool), "Should auto-unpause");
    }

    function test_setGuardian() public {
        address newGuardian = address(0x99);
        vm.prank(factoryOwner);
        brake.setGuardian(newGuardian);
        assertEq(brake.guardian(), newGuardian);
    }

    function test_setMaxPauseDuration() public {
        vm.prank(factoryOwner);
        brake.setMaxPauseDuration(3 days);
        assertEq(brake.maxPauseDuration(), 3 days);
    }

    function test_setMaxPauseDuration_revertsInvalid() public {
        vm.prank(factoryOwner);
        vm.expectRevert(EmergencyBrake.EmergencyBrakeInvalidDuration.selector);
        brake.setMaxPauseDuration(31 days);
    }

    function test_autoUnpauseTime() public {
        vm.prank(guardian);
        brake.pause(pool);
        uint256 expected = block.timestamp + 7 days;
        assertEq(brake.autoUnpauseTime(pool), expected);
    }

    function test_autoUnpauseTime_notPaused() public view {
        assertEq(brake.autoUnpauseTime(pool), 0);
    }
}
