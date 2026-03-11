// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../../src/liquidity/LPToken.sol";

contract LiquidityManagerTest is Test {
    LPToken public lpToken;
    address constant POOL = address(0x1);
    address constant MINTER = address(0x2);

    function setUp() public {
        lpToken = new LPToken("Test LP", "TLP", POOL, MINTER);
    }

    function test_lpToken_mint() public {
        vm.prank(MINTER);
        lpToken.mint(address(this), 1000e18);
        assertEq(lpToken.balanceOf(address(this)), 1000e18);
    }

    function test_lpToken_burn() public {
        vm.prank(MINTER);
        lpToken.mint(address(this), 1000e18);
        vm.prank(MINTER);
        lpToken.burn(address(this), 500e18);
        assertEq(lpToken.balanceOf(address(this)), 500e18);
    }

    function test_lpToken_revertsUnauthorizedMint() public {
        vm.expectRevert(LPToken.LPTokenUnauthorized.selector);
        lpToken.mint(address(this), 1000e18);
    }

    function test_lpToken_calculateShares_firstDeposit() public view {
        uint256 shares = lpToken.calculateShares(1000e18, 0);
        assertEq(shares, 1000e18, "First deposit shares = amount");
    }

    function test_lpToken_calculateShares_proportional() public {
        vm.prank(MINTER);
        lpToken.mint(address(0xBEEF), 1000e18);
        uint256 shares = lpToken.calculateShares(500e18, 2000e18);
        assertEq(shares, 250e18, "Proportional shares");
    }

    function test_lpToken_calculateWithdrawal() public {
        vm.prank(MINTER);
        lpToken.mint(address(this), 1000e18);
        uint256 withdrawal = lpToken.calculateWithdrawal(500e18, 2000e18);
        assertEq(withdrawal, 1000e18);
    }

    function test_lpToken_immutables() public view {
        assertEq(lpToken.pool(), POOL);
        assertEq(lpToken.minter(), MINTER);
    }
}
