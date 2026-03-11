// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Script.sol";
import "../src/periphery/PoolFactory.sol";
import "../src/periphery/SwapRouter.sol";
import "../src/periphery/Quoter.sol";
import "../src/periphery/PoolRegistry.sol";
import "../src/periphery/Multicall.sol";
import "../src/periphery/SelfPermit.sol";
import "../src/governance/EmergencyBrake.sol";
import "../src/governance/OwnershipManager.sol";
import "../src/governance/PoolGovernor.sol";
import "../src/fees/FeeEngine.sol";
import "../src/fees/FeeDistributor.sol";

/// @title DeployScript
/// @notice Deploy: Factory -> Router -> Quoter -> Registry -> Governance
/// @dev Deploys the complete AMM infrastructure in one transaction.
///      After deployment, the deployer is the owner of all governance contracts.
///
///      Usage:
///        forge script script/Deploy.s.sol:DeployScript --rpc-url $RPC --broadcast --verify
contract DeployScript is Script {
    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        console.log("Deployer:", deployer);
        console.log("Chain ID:", block.chainid);
        console.log("");

        vm.startBroadcast(deployerPrivateKey);

        // ============ Core Periphery ============

        // 1. Deploy Factory
        PoolFactory factory = new PoolFactory();
        console.log("PoolFactory deployed:", address(factory));

        // 2. Deploy Router
        SwapRouter router = new SwapRouter(address(factory));
        console.log("SwapRouter deployed:", address(router));

        // 3. Deploy Quoter
        Quoter quoter = new Quoter(address(factory));
        console.log("Quoter deployed:", address(quoter));

        // 4. Deploy Registry
        PoolRegistry registry = new PoolRegistry(address(factory));
        console.log("PoolRegistry deployed:", address(registry));

        // 5. Deploy Multicall
        Multicall multicall = new Multicall();
        console.log("Multicall deployed:", address(multicall));

        // 6. Deploy SelfPermit
        SelfPermit selfPermit = new SelfPermit();
        console.log("SelfPermit deployed:", address(selfPermit));

        // ============ Governance ============

        // 7. Deploy Emergency Brake (guardian = deployer initially)
        EmergencyBrake brake = new EmergencyBrake(deployer, deployer);
        console.log("EmergencyBrake deployed:", address(brake));

        // 8. Deploy Ownership Manager
        OwnershipManager ownership = new OwnershipManager(2 days);
        console.log("OwnershipManager deployed:", address(ownership));

        // 9. Deploy Pool Governor
        PoolGovernor governor = new PoolGovernor(1 days);
        console.log("PoolGovernor deployed:", address(governor));

        // ============ Fee Infrastructure ============

        // 10. Deploy Fee Engine (default parameters)
        FeeEngine feeEngine = new FeeEngine(
            3000,   // baseFee: 0.3%
            100,    // minFee: 0.01%
            10000,  // maxFee: 1%
            50      // volatilityMultiplier
        );
        console.log("FeeEngine deployed:", address(feeEngine));

        // 11. Deploy Fee Distributor (85% LP, 10% protocol, 5% referrer)
        FeeDistributor feeDistributor = new FeeDistributor(
            deployer,  // protocol treasury
            8500,      // LP share (85%)
            1000,      // protocol share (10%)
            500        // referrer share (5%)
        );
        console.log("FeeDistributor deployed:", address(feeDistributor));

        vm.stopBroadcast();

        // ============ Summary ============
        console.log("");
        console.log("=== Deployment Complete ===");
        console.log("PoolFactory:       ", address(factory));
        console.log("SwapRouter:        ", address(router));
        console.log("Quoter:            ", address(quoter));
        console.log("PoolRegistry:      ", address(registry));
        console.log("Multicall:         ", address(multicall));
        console.log("SelfPermit:        ", address(selfPermit));
        console.log("EmergencyBrake:    ", address(brake));
        console.log("OwnershipManager:  ", address(ownership));
        console.log("PoolGovernor:      ", address(governor));
        console.log("FeeEngine:         ", address(feeEngine));
        console.log("FeeDistributor:    ", address(feeDistributor));
        console.log("");
        console.log("Default fee tiers: 0.01% (1bps), 0.05% (5bps), 0.3% (30bps), 1% (100bps)");
        console.log("Default curve: alpha=10, threshold=0.8");
    }
}
