// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title EmergencyBrake
/// @notice Guardian-triggered emergency stop mechanism
/// @dev When activated, stops all swaps but allows liquidity withdrawal (so users can exit).
///      Auto-unpauses after maxPauseDuration (default 7 days) to prevent permanent lockout.
///      Only the guardian or factory owner can trigger.
contract EmergencyBrake {
    /// @notice The guardian address (can pause)
    address public guardian;

    /// @notice The factory owner (can pause and unpause)
    address public factoryOwner;

    /// @notice Maximum duration a pool can be paused (default 7 days)
    uint256 public maxPauseDuration;

    /// @notice Whether a specific pool is paused
    mapping(address => bool) public isPaused;

    /// @notice When the pool was paused
    mapping(address => uint256) public pauseTimestamp;

    /// @notice Whether ALL pools are paused (global emergency)
    bool public globalPause;

    /// @notice When the global pause was activated
    uint256 public globalPauseTimestamp;

    /// @dev Default max pause: 7 days
    uint256 internal constant DEFAULT_MAX_PAUSE = 7 days;

    error EmergencyBrakeUnauthorized();
    error EmergencyBrakeNotPaused();
    error EmergencyBrakeAlreadyPaused();
    error EmergencyBrakeInvalidDuration();

    event PoolPaused(address indexed pool, address indexed guardian, uint256 timestamp);
    event PoolUnpaused(address indexed pool, address indexed caller, uint256 timestamp);
    event GlobalPauseActivated(address indexed guardian, uint256 timestamp);
    event GlobalPauseDeactivated(address indexed caller, uint256 timestamp);
    event GuardianUpdated(address indexed oldGuardian, address indexed newGuardian);
    event MaxPauseDurationUpdated(uint256 oldDuration, uint256 newDuration);

    modifier onlyGuardianOrOwner() {
        if (msg.sender != guardian && msg.sender != factoryOwner) revert EmergencyBrakeUnauthorized();
        _;
    }

    modifier onlyFactoryOwner() {
        if (msg.sender != factoryOwner) revert EmergencyBrakeUnauthorized();
        _;
    }

    /// @param _guardian The initial guardian address
    /// @param _factoryOwner The factory owner address
    constructor(address _guardian, address _factoryOwner) {
        guardian = _guardian;
        factoryOwner = _factoryOwner;
        maxPauseDuration = DEFAULT_MAX_PAUSE;
    }

    /// @notice Pauses a specific pool (stops swaps, allows withdrawals)
    /// @param pool The pool address to pause
    function pause(address pool) external onlyGuardianOrOwner {
        if (isPaused[pool]) revert EmergencyBrakeAlreadyPaused();

        isPaused[pool] = true;
        pauseTimestamp[pool] = block.timestamp;

        emit PoolPaused(pool, msg.sender, block.timestamp);
    }

    /// @notice Unpauses a specific pool
    /// @param pool The pool address to unpause
    function unpause(address pool) external onlyGuardianOrOwner {
        if (!isPaused[pool]) revert EmergencyBrakeNotPaused();

        isPaused[pool] = false;
        pauseTimestamp[pool] = 0;

        emit PoolUnpaused(pool, msg.sender, block.timestamp);
    }

    /// @notice Activates a global pause (all pools)
    function pauseAll() external onlyGuardianOrOwner {
        if (globalPause) revert EmergencyBrakeAlreadyPaused();

        globalPause = true;
        globalPauseTimestamp = block.timestamp;

        emit GlobalPauseActivated(msg.sender, block.timestamp);
    }

    /// @notice Deactivates the global pause
    function unpauseAll() external onlyGuardianOrOwner {
        if (!globalPause) revert EmergencyBrakeNotPaused();

        globalPause = false;
        globalPauseTimestamp = 0;

        emit GlobalPauseDeactivated(msg.sender, block.timestamp);
    }

    /// @notice Checks if a pool is effectively paused (individual or global)
    /// @param pool The pool address to check
    /// @return paused Whether the pool is paused
    function isEffectivelyPaused(address pool) external view returns (bool paused) {
        // Check global pause first
        if (globalPause) {
            // Auto-unpause check
            if (block.timestamp > globalPauseTimestamp + maxPauseDuration) {
                return false; // Auto-unpaused
            }
            return true;
        }

        // Check individual pool pause
        if (isPaused[pool]) {
            if (block.timestamp > pauseTimestamp[pool] + maxPauseDuration) {
                return false; // Auto-unpaused
            }
            return true;
        }

        return false;
    }

    /// @notice Returns when a paused pool will auto-unpause
    /// @param pool The pool address
    /// @return timestamp The auto-unpause timestamp (0 if not paused)
    function autoUnpauseTime(address pool) external view returns (uint256 timestamp) {
        if (globalPause) {
            return globalPauseTimestamp + maxPauseDuration;
        }
        if (isPaused[pool]) {
            return pauseTimestamp[pool] + maxPauseDuration;
        }
        return 0;
    }

    /// @notice Updates the guardian address
    /// @param newGuardian The new guardian
    function setGuardian(address newGuardian) external onlyFactoryOwner {
        address oldGuardian = guardian;
        guardian = newGuardian;
        emit GuardianUpdated(oldGuardian, newGuardian);
    }

    /// @notice Updates the maximum pause duration
    /// @param newDuration The new max pause duration in seconds
    function setMaxPauseDuration(uint256 newDuration) external onlyFactoryOwner {
        if (newDuration < 1 hours || newDuration > 30 days) revert EmergencyBrakeInvalidDuration();

        uint256 oldDuration = maxPauseDuration;
        maxPauseDuration = newDuration;
        emit MaxPauseDurationUpdated(oldDuration, newDuration);
    }

    /// @notice Updates the factory owner (called when factory ownership changes)
    /// @param newOwner The new factory owner
    function setFactoryOwner(address newOwner) external onlyFactoryOwner {
        factoryOwner = newOwner;
    }
}
