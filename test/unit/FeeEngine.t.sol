// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../../src/fees/FeeEngine.sol";
import "../../src/fees/VolatilityTracker.sol";

contract FeeEngineTest is Test {
    FeeEngine public feeEngine;
    VolatilityTracker public volTracker;
    uint256 constant WAD = 1e18;

    function setUp() public {
        volTracker = new VolatilityTracker();
        volTracker.initialize(WAD); // Initial price = 1.0
        feeEngine = new FeeEngine(30, 1, 500, 20, 50, address(volTracker), address(this));
    }

    function test_constructor_params() public view {
        assertEq(feeEngine.baseFee(), 30);
        assertEq(feeEngine.minFee(), 1);
        assertEq(feeEngine.maxFee(), 500);
    }

    function test_getDynamicFee_baseOnly() public view {
        // With no volatility and balanced reserves, fee should be close to base
        uint24 fee = feeEngine.getDynamicFee(1000e18, 1000e18, WAD, WAD);
        assertGe(fee, 1);
        assertLe(fee, 500);
    }

    function test_getDynamicFee_imbalancedHigherFee() public view {
        uint24 feeBalanced = feeEngine.getDynamicFee(1000e18, 1000e18, WAD, WAD);
        uint24 feeImbalanced = feeEngine.getDynamicFee(100e18, 10000e18, WAD, WAD);
        assertGe(feeImbalanced, feeBalanced, "Imbalanced pool should have higher fee");
    }

    function test_getDynamicFee_highVolHigherFee() public {
        // Simulate high volatility
        volTracker.update(WAD * 2); // 100% price increase
        uint24 feeAfterVol = feeEngine.getDynamicFee(1000e18, 1000e18, WAD, WAD * 2);
        assertGt(feeAfterVol, 30, "High vol should increase fee above base");
    }

    function test_getDynamicFee_clampedToMax() public {
        // Create extreme conditions
        volTracker.update(WAD * 10);
        uint24 fee = feeEngine.getDynamicFee(10e18, 100000e18, WAD, WAD * 10);
        assertLe(fee, 500, "Fee should not exceed max");
    }

    function test_getDynamicFee_clampedToMin() public view {
        uint24 fee = feeEngine.getDynamicFee(1000e18, 1000e18, WAD, WAD);
        assertGe(fee, 1, "Fee should not go below min");
    }

    function test_setFeeParameters_authorized() public {
        feeEngine.setFeeParameters(50, 5, 600, 30, 60);
        assertEq(feeEngine.baseFee(), 50);
        assertEq(feeEngine.minFee(), 5);
        assertEq(feeEngine.maxFee(), 600);
    }

    function test_setFeeParameters_revertsUnauthorized() public {
        vm.prank(address(0xdead));
        vm.expectRevert(FeeEngine.FeeEngineUnauthorized.selector);
        feeEngine.setFeeParameters(50, 5, 600, 30, 60);
    }

    function test_setFeeParameters_revertsInvalidOrder() public {
        vm.expectRevert(FeeEngine.FeeEngineInvalidParams.selector);
        feeEngine.setFeeParameters(50, 100, 600, 30, 60); // minFee > baseFee
    }

    function test_updateVolatility() public {
        feeEngine.updateVolatility(WAD * 2);
        uint256 vol = feeEngine.getVolatility();
        assertGt(vol, 0, "Volatility should increase after price change");
    }

    function test_priceChangePremium() public view {
        uint24 feeNoChange = feeEngine.getDynamicFee(1000e18, 1000e18, WAD, WAD);
        uint24 feeWithChange = feeEngine.getDynamicFee(1000e18, 1000e18, WAD, WAD * 110 / 100);
        assertGe(feeWithChange, feeNoChange, "Price change should increase fee");
    }
}
