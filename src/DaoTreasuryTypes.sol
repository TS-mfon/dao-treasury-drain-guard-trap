// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

library DaoTreasuryTypes {
    bytes32 internal constant INVARIANT_ID = keccak256("drosera.trap.dao-treasury-drain.guard.v1");

    uint8 internal constant STATUS_OK = 1;
    uint8 internal constant STATUS_REGISTRY_INACTIVE = 2;
    uint8 internal constant STATUS_TARGET_MISSING = 3;
    uint8 internal constant STATUS_METRICS_CALL_FAILED = 4;
    uint8 internal constant STATUS_INVALID_METRICS = 5;
    uint8 internal constant STATUS_ALREADY_PAUSED = 6;

    uint8 internal constant PROPOSAL_NONE = 0;
    uint8 internal constant PROPOSAL_QUEUED = 1;
    uint8 internal constant PROPOSAL_EXECUTED = 2;
    uint8 internal constant PROPOSAL_CANCELED = 3;

    uint8 internal constant SEVERITY_WARNING = 1;
    uint8 internal constant SEVERITY_CRITICAL = 2;

    bytes32 internal constant REASON_INVALID_SAMPLE_WINDOW = bytes32(uint256(1 << 0));
    bytes32 internal constant REASON_REGISTRY_INACTIVE = bytes32(uint256(1 << 1));
    bytes32 internal constant REASON_TARGET_MISSING = bytes32(uint256(1 << 2));
    bytes32 internal constant REASON_METRICS_FAILED = bytes32(uint256(1 << 3));
    bytes32 internal constant REASON_INVALID_METRICS = bytes32(uint256(1 << 4));
    bytes32 internal constant REASON_ALREADY_PAUSED = bytes32(uint256(1 << 5));
    bytes32 internal constant REASON_LARGE_TREASURY_TRANSFER_QUEUED = bytes32(uint256(1 << 6));
    bytes32 internal constant REASON_LARGE_TOKEN_APPROVAL = bytes32(uint256(1 << 7));
    bytes32 internal constant REASON_TIMELOCK_DELAY_REDUCED = bytes32(uint256(1 << 8));
    bytes32 internal constant REASON_EXECUTOR_CHANGED = bytes32(uint256(1 << 9));
    bytes32 internal constant REASON_OWNER_CHANGED = bytes32(uint256(1 << 10));
    bytes32 internal constant REASON_MULTISIG_THRESHOLD_DROPPED = bytes32(uint256(1 << 11));
    bytes32 internal constant REASON_TREASURY_BALANCE_SHOCK = bytes32(uint256(1 << 12));

    struct Metrics {
        uint256 treasuryEthBalance;
        uint256 treasuryTokenBalance;
        uint256 totalTreasuryValue;
        uint256 latestProposalId;
        address latestProposalTarget;
        uint256 latestProposalValue;
        bytes32 latestProposalCalldataHash;
        uint256 latestProposalEta;
        uint8 proposalState;
        address proposer;
        uint256 votesFor;
        uint256 votesAgainst;
        uint256 quorum;
        uint256 timelockDelay;
        address executor;
        address owner;
        address guardian;
        uint256 approvalAmount;
        address approvalSpender;
        bool approvalSpenderAllowlisted;
        uint256 multisigThreshold;
        uint256 multisigSignerCount;
        bool paused;
        bool proposalExecuted;
        bool proposalCanceled;
    }

    struct CollectOutput {
        uint8 schemaVersion;
        uint8 status;
        bytes32 invariantId;
        bytes32 environmentId;
        address registry;
        address treasury;
        uint256 blockNumber;
        uint256 blockTimestamp;
        uint256 treasuryEthBalance;
        uint256 treasuryTokenBalance;
        uint256 totalTreasuryValue;
        uint256 latestProposalId;
        address latestProposalTarget;
        uint256 latestProposalValue;
        bytes32 latestProposalCalldataHash;
        uint256 latestProposalEta;
        uint8 proposalState;
        address proposer;
        uint256 votesFor;
        uint256 votesAgainst;
        uint256 quorum;
        uint256 timelockDelay;
        address executor;
        address owner;
        address guardian;
        uint256 approvalAmount;
        address approvalSpender;
        bool approvalSpenderAllowlisted;
        uint256 multisigThreshold;
        uint256 multisigSignerCount;
        bool paused;
        bool proposalExecuted;
        bool proposalCanceled;
    }

    struct Incident {
        bytes32 invariantId;
        bytes32 environmentId;
        address treasury;
        uint256 blockNumber;
        uint256 totalTreasuryValue;
        uint256 latestProposalId;
        address latestProposalTarget;
        uint256 latestProposalValue;
        uint256 latestProposalEta;
        address approvalSpender;
        uint256 approvalAmount;
        address executor;
        address owner;
        uint256 timelockDelay;
        bytes32 reasonBitmap;
        bytes extraData;
    }
}

