// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../mocks/MockFlashBorrower.sol";

contract FlashLoanTest is Test {
    MockFlashBorrower public borrower;

    function setUp() public {
        borrower = new MockFlashBorrower();
    }

    function test_borrower_defaultRepay() public view {
        assertTrue(borrower.shouldRepay());
    }

    function test_borrower_setRepay() public {
        borrower.setRepay(false);
        assertFalse(borrower.shouldRepay());
    }
}
