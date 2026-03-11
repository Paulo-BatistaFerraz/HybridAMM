// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "./ParameterBounds.sol";
import "./OwnershipManager.sol";

/// @title PoolGovernor
/// @notice Governs tunable parameters per pool with timelock protection
/// @dev All parameter changes go through a propose-wait-execute flow. The timelock prevents
///      surprise governance changes by giving users time to exit if they disagree.
contract PoolGovernor {
    using ParameterBounds for uint256;
    using ParameterBounds for uint24;
    using ParameterBounds for uint8;

    /// @notice Types of parameter changes
    enum ParameterType {
        CurveAlpha,
        CurveThreshold,
        BaseFee,
        MinFee,
        MaxFee,
        VolMultiplier,
        ImbalanceMultiplier,
        ProtocolFee
    }

    /// @notice A pending parameter change
    struct Proposal {
        address pool;
        ParameterType paramType;
        uint256 newValue;
        uint256 proposedAt;
        bool executed;
        bool cancelled;
    }

    /// @notice The ownership manager (controls who can govern)
    OwnershipManager public immutable ownershipManager;

    /// @notice The timelock delay for parameter changes
    uint256 public timelockDelay;

    /// @notice All proposals
    Proposal[] public proposals;

    /// @notice Active proposal count per pool (prevents spam)
    mapping(address => uint256) public activeProposalCount;

    /// @dev Maximum active proposals per pool
    uint256 internal constant MAX_PROPOSALS_PER_POOL = 5;

    error GovernorUnauthorized();
    error GovernorTimelockNotElapsed();
    error GovernorProposalAlreadyExecuted();
    error GovernorProposalCancelled();
    error GovernorTooManyProposals();
    error GovernorInvalidParameter();

    event ParameterProposed(uint256 indexed proposalId, address indexed pool, ParameterType paramType, uint256 newValue);
    event ParameterExecuted(uint256 indexed proposalId, address indexed pool, ParameterType paramType, uint256 oldValue, uint256 newValue);
    event ProposalCancelled(uint256 indexed proposalId);
    event TimelockDelayUpdated(uint256 oldDelay, uint256 newDelay);

    modifier onlyOwner() {
        if (msg.sender != ownershipManager.owner()) revert GovernorUnauthorized();
        _;
    }

    /// @param _ownershipManager The ownership manager contract
    /// @param _timelockDelay The initial timelock delay
    constructor(address _ownershipManager, uint256 _timelockDelay) {
        ownershipManager = OwnershipManager(_ownershipManager);
        timelockDelay = _timelockDelay;
    }

    /// @notice Proposes a parameter change for a pool
    /// @param pool The pool address
    /// @param paramType The type of parameter to change
    /// @param newValue The proposed new value
    /// @return proposalId The ID of the created proposal
    function proposeParameterChange(
        address pool,
        ParameterType paramType,
        uint256 newValue
    ) external onlyOwner returns (uint256 proposalId) {
        if (activeProposalCount[pool] >= MAX_PROPOSALS_PER_POOL) revert GovernorTooManyProposals();

        // Validate parameter bounds
        _validateParameter(paramType, newValue);

        proposalId = proposals.length;
        proposals.push(Proposal({
            pool: pool,
            paramType: paramType,
            newValue: newValue,
            proposedAt: block.timestamp,
            executed: false,
            cancelled: false
        }));

        activeProposalCount[pool]++;

        emit ParameterProposed(proposalId, pool, paramType, newValue);
    }

    /// @notice Executes a pending proposal after the timelock
    /// @param proposalId The proposal ID to execute
    function executeProposal(uint256 proposalId) external onlyOwner {
        Proposal storage proposal = proposals[proposalId];

        if (proposal.executed) revert GovernorProposalAlreadyExecuted();
        if (proposal.cancelled) revert GovernorProposalCancelled();
        if (block.timestamp < proposal.proposedAt + timelockDelay) revert GovernorTimelockNotElapsed();

        proposal.executed = true;
        activeProposalCount[proposal.pool]--;

        // Execute the parameter change
        // In a real implementation, this would call the pool or fee engine
        // Here we emit the event and the off-chain system or the pool itself reads it
        emit ParameterExecuted(
            proposalId,
            proposal.pool,
            proposal.paramType,
            0, // Old value would be read from the pool
            proposal.newValue
        );
    }

    /// @notice Cancels a pending proposal
    /// @param proposalId The proposal ID to cancel
    function cancelProposal(uint256 proposalId) external onlyOwner {
        Proposal storage proposal = proposals[proposalId];

        if (proposal.executed) revert GovernorProposalAlreadyExecuted();
        if (proposal.cancelled) revert GovernorProposalCancelled();

        proposal.cancelled = true;
        activeProposalCount[proposal.pool]--;

        emit ProposalCancelled(proposalId);
    }

    /// @notice Updates the timelock delay
    /// @param newDelay The new delay in seconds
    function setTimelockDelay(uint256 newDelay) external onlyOwner {
        if (!ParameterBounds.validateTimelockDelay(newDelay)) revert GovernorInvalidParameter();

        uint256 oldDelay = timelockDelay;
        timelockDelay = newDelay;
        emit TimelockDelayUpdated(oldDelay, newDelay);
    }

    /// @notice Returns the number of proposals
    /// @return count The total proposal count
    function proposalCount() external view returns (uint256 count) {
        return proposals.length;
    }

    /// @notice Returns a proposal's details
    /// @param proposalId The proposal ID
    /// @return The proposal data
    function getProposal(uint256 proposalId) external view returns (Proposal memory) {
        return proposals[proposalId];
    }

    /// @notice Returns the time until a proposal can be executed
    /// @param proposalId The proposal ID
    /// @return secondsRemaining Seconds until executable (0 if ready)
    function timeUntilExecutable(uint256 proposalId) external view returns (uint256 secondsRemaining) {
        Proposal storage proposal = proposals[proposalId];
        uint256 executeAfter = proposal.proposedAt + timelockDelay;
        if (block.timestamp >= executeAfter) return 0;
        return executeAfter - block.timestamp;
    }

    // ============ Internal ============

    function _validateParameter(ParameterType paramType, uint256 value) internal pure {
        if (paramType == ParameterType.CurveAlpha) {
            if (!ParameterBounds.validateAlpha(value)) revert GovernorInvalidParameter();
        } else if (paramType == ParameterType.CurveThreshold) {
            if (!ParameterBounds.validateThreshold(value)) revert GovernorInvalidParameter();
        } else if (paramType == ParameterType.BaseFee) {
            if (!ParameterBounds.validateBaseFee(uint24(value))) revert GovernorInvalidParameter();
        } else if (paramType == ParameterType.MinFee || paramType == ParameterType.MaxFee) {
            if (!ParameterBounds.validateFee(uint24(value))) revert GovernorInvalidParameter();
        } else if (paramType == ParameterType.VolMultiplier) {
            if (!ParameterBounds.validateVolMultiplier(value)) revert GovernorInvalidParameter();
        } else if (paramType == ParameterType.ImbalanceMultiplier) {
            if (!ParameterBounds.validateImbalanceMultiplier(value)) revert GovernorInvalidParameter();
        } else if (paramType == ParameterType.ProtocolFee) {
            if (!ParameterBounds.validateProtocolFee(uint8(value))) revert GovernorInvalidParameter();
        }
    }
}
