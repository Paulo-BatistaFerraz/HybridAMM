// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title OwnershipManager
/// @notice Two-step ownership transfer with timelock delay
/// @dev Prevents accidental ownership transfers by requiring the new owner to explicitly
///      accept the role. Includes a configurable delay period before transfer takes effect.
///      Renouncing ownership has a 7-day delay to prevent accidental lockout.
contract OwnershipManager {
    /// @notice The current owner
    address public owner;

    /// @notice The proposed new owner (pending acceptance)
    address public pendingOwner;

    /// @notice Timestamp when the proposal was made
    uint256 public proposalTimestamp;

    /// @notice The delay before ownership transfer can be accepted (default 48h)
    uint256 public transferDelay;

    /// @notice Whether a renounce is pending
    bool public renouncePending;

    /// @notice Timestamp when renounce was initiated
    uint256 public renounceTimestamp;

    /// @dev Default transfer delay: 48 hours
    uint256 internal constant DEFAULT_TRANSFER_DELAY = 48 hours;

    /// @dev Renounce delay: 7 days
    uint256 internal constant RENOUNCE_DELAY = 7 days;

    error OwnershipUnauthorized();
    error OwnershipTransferTooEarly();
    error OwnershipNoProposal();
    error OwnershipRenounceTooEarly();
    error OwnershipInvalidDelay();
    error OwnershipZeroAddress();

    event OwnershipTransferProposed(address indexed currentOwner, address indexed proposedOwner, uint256 timestamp);
    event OwnershipTransferred(address indexed previousOwner, address indexed newOwner);
    event OwnershipTransferCancelled(address indexed currentOwner, address indexed cancelledProposal);
    event RenounceInitiated(address indexed owner, uint256 executeAfter);
    event RenounceCancelled(address indexed owner);
    event TransferDelayUpdated(uint256 oldDelay, uint256 newDelay);

    modifier onlyOwner() {
        if (msg.sender != owner) revert OwnershipUnauthorized();
        _;
    }

    /// @param _owner The initial owner
    /// @param _transferDelay The transfer delay in seconds (0 = use default)
    constructor(address _owner, uint256 _transferDelay) {
        if (_owner == address(0)) revert OwnershipZeroAddress();
        owner = _owner;
        transferDelay = _transferDelay > 0 ? _transferDelay : DEFAULT_TRANSFER_DELAY;
    }

    /// @notice Proposes a new owner
    /// @param newOwner The proposed new owner address
    function proposeNewOwner(address newOwner) external onlyOwner {
        if (newOwner == address(0)) revert OwnershipZeroAddress();

        pendingOwner = newOwner;
        proposalTimestamp = block.timestamp;

        emit OwnershipTransferProposed(owner, newOwner, block.timestamp);
    }

    /// @notice Accepts the ownership transfer (called by the proposed owner)
    /// @dev Can only be called after the transfer delay has elapsed
    function acceptOwnership() external {
        if (msg.sender != pendingOwner) revert OwnershipUnauthorized();
        if (proposalTimestamp == 0) revert OwnershipNoProposal();
        if (block.timestamp < proposalTimestamp + transferDelay) revert OwnershipTransferTooEarly();

        address oldOwner = owner;
        owner = pendingOwner;
        pendingOwner = address(0);
        proposalTimestamp = 0;

        // Cancel any pending renounce
        if (renouncePending) {
            renouncePending = false;
            renounceTimestamp = 0;
        }

        emit OwnershipTransferred(oldOwner, owner);
    }

    /// @notice Cancels a pending ownership transfer
    function cancelTransfer() external onlyOwner {
        address cancelled = pendingOwner;
        pendingOwner = address(0);
        proposalTimestamp = 0;

        emit OwnershipTransferCancelled(owner, cancelled);
    }

    /// @notice Initiates ownership renouncement (7-day delay)
    /// @dev After 7 days, executeRenounce() can be called to set owner to address(0)
    function initiateRenounce() external onlyOwner {
        renouncePending = true;
        renounceTimestamp = block.timestamp;

        emit RenounceInitiated(owner, block.timestamp + RENOUNCE_DELAY);
    }

    /// @notice Executes the ownership renouncement after the delay
    function executeRenounce() external onlyOwner {
        if (!renouncePending) revert OwnershipNoProposal();
        if (block.timestamp < renounceTimestamp + RENOUNCE_DELAY) revert OwnershipRenounceTooEarly();

        address oldOwner = owner;
        owner = address(0);
        renouncePending = false;
        renounceTimestamp = 0;
        pendingOwner = address(0);
        proposalTimestamp = 0;

        emit OwnershipTransferred(oldOwner, address(0));
    }

    /// @notice Cancels a pending renouncement
    function cancelRenounce() external onlyOwner {
        renouncePending = false;
        renounceTimestamp = 0;

        emit RenounceCancelled(owner);
    }

    /// @notice Updates the transfer delay
    /// @param newDelay The new delay in seconds
    function setTransferDelay(uint256 newDelay) external onlyOwner {
        if (newDelay < 1 hours || newDelay > 30 days) revert OwnershipInvalidDelay();

        uint256 oldDelay = transferDelay;
        transferDelay = newDelay;

        emit TransferDelayUpdated(oldDelay, newDelay);
    }

    /// @notice Returns time until ownership transfer can be accepted
    /// @return secondsRemaining Seconds until the transfer can be accepted (0 if ready)
    function timeUntilTransfer() external view returns (uint256 secondsRemaining) {
        if (proposalTimestamp == 0) return type(uint256).max;
        uint256 executeAfter = proposalTimestamp + transferDelay;
        if (block.timestamp >= executeAfter) return 0;
        return executeAfter - block.timestamp;
    }
}
