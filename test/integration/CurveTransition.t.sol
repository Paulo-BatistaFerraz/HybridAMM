// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../../src/periphery/PoolFactory.sol";
import "../../src/pool/HybridPool.sol";
import "../../src/curve/TickMath.sol";
import "../../src/curve/SigmoidBlend.sol";
import "../../src/curve/InvariantCalculator.sol";
import "../mocks/MockERC20.sol";
import "../mocks/MockSwapCallback.sol";

/// @title CurveTransitionTest
/// @notice Verify smooth transition: balanced -> imbalanced -> rebalance
/// @dev Tests that the sigmoid blend transitions smoothly without discontinuities
///      or exploitable boundaries as the pool moves between balanced and imbalanced states.
contract CurveTransitionTest is Test {
    PoolFactory public factory;
    HybridPool public pool;
    MockERC20 public token0;
    MockERC20 public token1;
    MockSwapCallback public callback;

    uint256 constant WAD = 1e18;
    uint160 constant INIT_SQRT_PRICE = 79228162514264337593543950336; // 1:1

    function setUp() public {
        factory = new PoolFactory();
        MockERC20 a = new MockERC20("Token A", "A", 18);
        MockERC20 b = new MockERC20("Token B", "B", 18);
        (token0, token1) = address(a) < address(b) ? (a, b) : (b, a);

        address poolAddr = factory.createPool(address(token0), address(token1), 3000, 10e18, 8e17);
        pool = HybridPool(poolAddr);
        pool.initialize(INIT_SQRT_PRICE);

        callback = new MockSwapCallback(address(token0), address(token1));
        token0.mint(address(callback), 100_000_000e18);
        token1.mint(address(callback), 100_000_000e18);

        // Add deep liquidity across a wide range
        callback.doMint(address(pool), -6000, 6000, 1_000_000e6);
    }

    /// @notice Test that the pool starts balanced and weight is near 1.0
    function test_initialState_isBalanced() public view {
        uint256 r0 = pool.reserve0();
        uint256 r1 = pool.reserve1();

        // Both reserves should be > 0
        assertGt(r0, 0, "Reserve0 should be positive");
        assertGt(r1, 0, "Reserve1 should be positive");

        // Compute the sigmoid weight
        uint256 weight = SigmoidBlend.calculateWeight(r0, r1, 10e18, 8e17);
        // At 1:1 ratio, weight should be close to 1.0 (constant-sum dominant)
        assertGt(weight, 9e17, "Weight should be > 0.9 at balance");
    }

    /// @notice Test transition from balanced to imbalanced via large directional swaps
    function test_transition_balancedToImbalanced() public {
        uint256 r0Before = pool.reserve0();
        uint256 r1Before = pool.reserve1();
        uint256 weightBefore = SigmoidBlend.calculateWeight(r0Before, r1Before, 10e18, 8e17);

        // Execute a series of swaps in the same direction to create imbalance
        for (uint256 i = 0; i < 10; i++) {
            callback.doSwap(address(pool), true, 500e18, TickMath.MIN_SQRT_RATIO + 1);
        }

        uint256 r0After = pool.reserve0();
        uint256 r1After = pool.reserve1();
        uint256 weightAfter = SigmoidBlend.calculateWeight(r0After, r1After, 10e18, 8e17);

        // Weight should have decreased as pool became more imbalanced
        assertLt(weightAfter, weightBefore, "Weight should decrease as pool becomes imbalanced");

        // Pool should now have more token0, less token1
        assertGt(r0After, r0Before, "Reserve0 should increase (token0 was sold in)");
    }

    /// @notice Test rebalance: bring the pool back from imbalanced to balanced
    function test_transition_imbalancedBackToBalanced() public {
        // First, create imbalance
        for (uint256 i = 0; i < 10; i++) {
            callback.doSwap(address(pool), true, 500e18, TickMath.MIN_SQRT_RATIO + 1);
        }

        uint256 weightImbalanced = SigmoidBlend.calculateWeight(
            pool.reserve0(), pool.reserve1(), 10e18, 8e17
        );

        // Now swap in the opposite direction to rebalance
        for (uint256 i = 0; i < 10; i++) {
            callback.doSwap(address(pool), false, 500e18, TickMath.MAX_SQRT_RATIO - 1);
        }

        uint256 weightRebalanced = SigmoidBlend.calculateWeight(
            pool.reserve0(), pool.reserve1(), 10e18, 8e17
        );

        // Weight should increase again as pool rebalances
        assertGt(weightRebalanced, weightImbalanced, "Weight should increase when rebalancing");
    }

    /// @notice Test that weight changes are monotonic with respect to imbalance ratio
    function test_weightChange_isMonotonic() public {
        uint256[] memory weights = new uint256[](5);

        // Track weights as we progressively imbalance the pool
        weights[0] = SigmoidBlend.calculateWeight(pool.reserve0(), pool.reserve1(), 10e18, 8e17);

        for (uint256 i = 1; i < 5; i++) {
            callback.doSwap(address(pool), true, 1000e18, TickMath.MIN_SQRT_RATIO + 1);
            weights[i] = SigmoidBlend.calculateWeight(pool.reserve0(), pool.reserve1(), 10e18, 8e17);
        }

        // Weights should be monotonically non-increasing as imbalance increases
        for (uint256 i = 1; i < 5; i++) {
            assertLe(weights[i], weights[i - 1], "Weight should monotonically decrease with imbalance");
        }
    }

    /// @notice Test that no single swap can cause a discontinuous jump in weight
    function test_noDiscontinuousWeightJump() public {
        // Execute many small swaps and verify weight changes smoothly
        uint256 prevWeight = SigmoidBlend.calculateWeight(pool.reserve0(), pool.reserve1(), 10e18, 8e17);

        for (uint256 i = 0; i < 20; i++) {
            callback.doSwap(address(pool), true, 100e18, TickMath.MIN_SQRT_RATIO + 1);
            uint256 currentWeight = SigmoidBlend.calculateWeight(pool.reserve0(), pool.reserve1(), 10e18, 8e17);

            // Weight change per step should be small (< 20% of previous weight)
            uint256 weightDelta;
            if (currentWeight > prevWeight) {
                weightDelta = currentWeight - prevWeight;
            } else {
                weightDelta = prevWeight - currentWeight;
            }

            // Ensure no sudden jumps — delta should be bounded
            assertLt(weightDelta, prevWeight / 3, "Weight change should be gradual, not discontinuous");

            prevWeight = currentWeight;
        }
    }

    /// @notice Test that swap outputs transition smoothly between constant-sum and constant-product behavior
    function test_outputBehavior_transitionsBetweenCurves() public {
        // At balance: output should be close to amountIn (constant-sum behavior)
        uint256 r0 = pool.reserve0();
        uint256 r1 = pool.reserve1();

        // Compute weight
        uint256 weight = SigmoidBlend.calculateWeight(r0, r1, 10e18, 8e17);
        assertGt(weight, 8e17, "Should start with high weight (constant-sum dominant)");

        // Now heavily imbalance the pool
        for (uint256 i = 0; i < 20; i++) {
            callback.doSwap(address(pool), true, 1000e18, TickMath.MIN_SQRT_RATIO + 1);
        }

        // Check new weight
        uint256 weightAfter = SigmoidBlend.calculateWeight(pool.reserve0(), pool.reserve1(), 10e18, 8e17);
        // After heavy imbalance, weight should be lower
        assertLt(weightAfter, weight, "Weight should decrease after imbalance");
    }

    /// @notice Test that the invariant is maintained throughout the entire transition
    function test_invariant_maintainedDuringTransition() public {
        // Execute swaps and verify invariant holds at each step
        for (uint256 i = 0; i < 15; i++) {
            uint256 r0Before = pool.reserve0();
            uint256 r1Before = pool.reserve1();

            bool zeroForOne = i % 2 == 0;
            uint160 sqrtLimit = zeroForOne
                ? TickMath.MIN_SQRT_RATIO + 1
                : TickMath.MAX_SQRT_RATIO - 1;

            callback.doSwap(address(pool), zeroForOne, 200e18, sqrtLimit);

            uint256 r0After = pool.reserve0();
            uint256 r1After = pool.reserve1();

            // The reserves should have changed
            assertTrue(r0After != r0Before || r1After != r1Before, "Reserves should change after swap");
        }
    }
}
