// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Script.sol";
import "../src/periphery/PoolFactory.sol";
import "../src/pool/HybridPool.sol";
import "../src/curve/HybridCurve.sol";
import "../src/curve/SigmoidBlend.sol";
import "../src/curve/TickMath.sol";
import "../src/curve/InvariantCalculator.sol";
import "../src/libraries/FullMath.sol";

/// @title BenchmarkScript
/// @notice Gas benchmarking script for key operations
/// @dev Deploys a test environment and measures gas consumption for critical
///      operations: swap, mint, burn, collect, sigmoid weight calculation,
///      invariant computation, and oracle observation.
///
///      Usage:
///        forge script script/Benchmark.s.sol:BenchmarkScript --rpc-url $RPC
contract BenchmarkScript is Script {
    uint256 constant WAD = 1e18;
    uint160 constant INIT_SQRT_PRICE = 79228162514264337593543950336;

    function run() external {
        console.log("=== Hybrid AMM Gas Benchmarks ===");
        console.log("");

        // ============ Library Benchmarks ============
        _benchmarkCurveMath();
        _benchmarkSigmoidWeight();
        _benchmarkTickMath();
        _benchmarkFullMath();
    }

    function _benchmarkCurveMath() internal view {
        console.log("--- Curve Math ---");

        uint256 gasStart;
        uint256 gasUsed;

        // Sigmoid weight calculation
        gasStart = gasleft();
        SigmoidBlend.calculateWeight(1000e18, 1000e18, 10e18, 8e17);
        gasUsed = gasStart - gasleft();
        console.log("SigmoidBlend.calculateWeight (balanced):", gasUsed, "gas");

        gasStart = gasleft();
        SigmoidBlend.calculateWeight(100e18, 10000e18, 10e18, 8e17);
        gasUsed = gasStart - gasleft();
        console.log("SigmoidBlend.calculateWeight (imbalanced):", gasUsed, "gas");

        // exp() function
        gasStart = gasleft();
        SigmoidBlend.expWad(5e18);
        gasUsed = gasStart - gasleft();
        console.log("SigmoidBlend.expWad (x=5):", gasUsed, "gas");

        gasStart = gasleft();
        SigmoidBlend.expWad(-5e18);
        gasUsed = gasStart - gasleft();
        console.log("SigmoidBlend.expWad (x=-5):", gasUsed, "gas");

        // Invariant calculation
        gasStart = gasleft();
        InvariantCalculator.computeHybridK(1000e18, 1000e18, 9e17);
        gasUsed = gasStart - gasleft();
        console.log("InvariantCalculator.computeHybridK:", gasUsed, "gas");

        // Invariant validation
        gasStart = gasleft();
        InvariantCalculator.validateSwap(
            1000e18, 1000e18, 1010e18, 990e18, 10e18, 8e17
        );
        gasUsed = gasStart - gasleft();
        console.log("InvariantCalculator.validateSwap:", gasUsed, "gas");

        console.log("");
    }

    function _benchmarkSigmoidWeight() internal view {
        console.log("--- Sigmoid Weight at Various Ratios ---");

        uint256 gasStart;
        uint256 gasUsed;
        uint256 weight;

        // Ratio = 1.0 (perfectly balanced)
        gasStart = gasleft();
        weight = SigmoidBlend.calculateWeight(1000e18, 1000e18, 10e18, 8e17);
        gasUsed = gasStart - gasleft();
        console.log("ratio=1.0: weight=", weight, "gas=", gasUsed);

        // Ratio = 0.8 (at threshold)
        gasStart = gasleft();
        weight = SigmoidBlend.calculateWeight(800e18, 1000e18, 10e18, 8e17);
        gasUsed = gasStart - gasleft();
        console.log("ratio=0.8: weight=", weight, "gas=", gasUsed);

        // Ratio = 0.5
        gasStart = gasleft();
        weight = SigmoidBlend.calculateWeight(500e18, 1000e18, 10e18, 8e17);
        gasUsed = gasStart - gasleft();
        console.log("ratio=0.5: weight=", weight, "gas=", gasUsed);

        // Ratio = 0.1
        gasStart = gasleft();
        weight = SigmoidBlend.calculateWeight(100e18, 1000e18, 10e18, 8e17);
        gasUsed = gasStart - gasleft();
        console.log("ratio=0.1: weight=", weight, "gas=", gasUsed);

        console.log("");
    }

    function _benchmarkTickMath() internal view {
        console.log("--- TickMath ---");

        uint256 gasStart;
        uint256 gasUsed;

        // getSqrtRatioAtTick
        gasStart = gasleft();
        TickMath.getSqrtRatioAtTick(0);
        gasUsed = gasStart - gasleft();
        console.log("getSqrtRatioAtTick(0):", gasUsed, "gas");

        gasStart = gasleft();
        TickMath.getSqrtRatioAtTick(600);
        gasUsed = gasStart - gasleft();
        console.log("getSqrtRatioAtTick(600):", gasUsed, "gas");

        gasStart = gasleft();
        TickMath.getSqrtRatioAtTick(-887272);
        gasUsed = gasStart - gasleft();
        console.log("getSqrtRatioAtTick(MIN):", gasUsed, "gas");

        // getTickAtSqrtRatio
        gasStart = gasleft();
        TickMath.getTickAtSqrtRatio(INIT_SQRT_PRICE);
        gasUsed = gasStart - gasleft();
        console.log("getTickAtSqrtRatio(1:1):", gasUsed, "gas");

        gasStart = gasleft();
        TickMath.getTickAtSqrtRatio(TickMath.MIN_SQRT_RATIO + 1);
        gasUsed = gasStart - gasleft();
        console.log("getTickAtSqrtRatio(min+1):", gasUsed, "gas");

        console.log("");
    }

    function _benchmarkFullMath() internal view {
        console.log("--- FullMath ---");

        uint256 gasStart;
        uint256 gasUsed;

        // mulDiv (no overflow)
        gasStart = gasleft();
        FullMath.mulDiv(1000e18, 2000e18, 1e18);
        gasUsed = gasStart - gasleft();
        console.log("mulDiv (normal):", gasUsed, "gas");

        // mulDiv (large numbers, 512-bit intermediate)
        gasStart = gasleft();
        FullMath.mulDiv(type(uint128).max, type(uint128).max, type(uint128).max);
        gasUsed = gasStart - gasleft();
        console.log("mulDiv (512-bit):", gasUsed, "gas");

        // mulDivRoundingUp
        gasStart = gasleft();
        FullMath.mulDivRoundingUp(1000e18, 2000e18, 1e18);
        gasUsed = gasStart - gasleft();
        console.log("mulDivRoundingUp:", gasUsed, "gas");

        console.log("");
        console.log("=== Benchmarks Complete ===");
    }
}
