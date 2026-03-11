// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Script.sol";
import "../src/periphery/PoolFactory.sol";
import "../src/pool/HybridPool.sol";
import "../src/fees/FeeEngine.sol";

/// @title ConfigureFeesScript
/// @notice Set fee tiers and protocol fee for pools
/// @dev Allows the factory owner to configure fee tiers, set protocol fees on
///      existing pools, and update default curve parameters.
///
///      Environment variables:
///        PRIVATE_KEY       - Owner private key
///        FACTORY           - PoolFactory address
///        ACTION            - One of: "enable_tier", "set_protocol_fee", "set_defaults"
///
///      For "enable_tier":
///        NEW_FEE           - Fee amount (e.g., 2500 for 0.25%)
///        TICK_SPACING      - Tick spacing for this tier
///
///      For "set_protocol_fee":
///        POOL              - Pool address
///        PROTOCOL_FEE      - Protocol fee percentage (0-50)
///
///      For "set_defaults":
///        DEFAULT_ALPHA     - Default curve alpha (WAD)
///        DEFAULT_THRESHOLD - Default curve threshold (WAD)
///
///      Usage:
///        ACTION=enable_tier NEW_FEE=2500 TICK_SPACING=50 \
///          forge script script/ConfigureFees.s.sol:ConfigureFeesScript --rpc-url $RPC --broadcast
contract ConfigureFeesScript is Script {
    function run() external {
        uint256 ownerPrivateKey = vm.envUint("PRIVATE_KEY");
        address owner = vm.addr(ownerPrivateKey);
        address factoryAddr = vm.envAddress("FACTORY");
        string memory action = vm.envString("ACTION");

        PoolFactory factory = PoolFactory(factoryAddr);

        console.log("Owner:", owner);
        console.log("Factory:", factoryAddr);
        console.log("Action:", action);
        console.log("");

        vm.startBroadcast(ownerPrivateKey);

        if (keccak256(bytes(action)) == keccak256("enable_tier")) {
            _enableTier(factory);
        } else if (keccak256(bytes(action)) == keccak256("set_protocol_fee")) {
            _setProtocolFee(factory);
        } else if (keccak256(bytes(action)) == keccak256("set_defaults")) {
            _setDefaults(factory);
        } else {
            console.log("Unknown action. Use: enable_tier, set_protocol_fee, set_defaults");
        }

        vm.stopBroadcast();
    }

    function _enableTier(PoolFactory factory) internal {
        uint24 fee = uint24(vm.envUint("NEW_FEE"));
        int24 tickSpacing = int24(int256(vm.envUint("TICK_SPACING")));

        factory.enableFeeTier(fee, tickSpacing);

        console.log("=== Fee Tier Enabled ===");
        console.log("Fee:", fee);
        console.log("Tick spacing:", uint256(int256(tickSpacing)));
    }

    function _setProtocolFee(PoolFactory factory) internal {
        address poolAddr = vm.envAddress("POOL");
        uint8 protocolFee = uint8(vm.envUint("PROTOCOL_FEE"));

        HybridPool pool = HybridPool(poolAddr);
        pool.setFeeProtocol(protocolFee);

        console.log("=== Protocol Fee Set ===");
        console.log("Pool:", poolAddr);
        console.log("Protocol fee:", protocolFee, "%");
    }

    function _setDefaults(PoolFactory factory) internal {
        uint256 alpha = vm.envUint("DEFAULT_ALPHA");
        uint256 threshold = vm.envUint("DEFAULT_THRESHOLD");

        factory.setDefaultCurveParams(alpha, threshold);

        console.log("=== Default Curve Parameters Updated ===");
        console.log("Alpha:", alpha);
        console.log("Threshold:", threshold);
    }
}
