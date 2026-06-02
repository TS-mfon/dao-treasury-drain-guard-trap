// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "./DaoTreasuryTypes.sol";

contract DaoTreasuryRegistryMock {
    bool public active = true;
    bytes32 public environmentId = keccak256("dao-treasury-demo");
    address public monitoredTreasury;
    address public responseExecutor;

    function setMonitoredTreasury(address treasury_) external {
        monitoredTreasury = treasury_;
    }

    function setResponseExecutor(address executor_) external {
        responseExecutor = executor_;
    }
}

contract DaoTreasuryMock {
    uint256 public treasuryEthBalance = 1_000 ether;
    uint256 public treasuryTokenBalance = 1_000_000 ether;
    uint256 public latestProposalId = 1;
    address public latestProposalTarget = address(0xD00D);
    uint256 public latestProposalValue;
    bytes32 public latestProposalCalldataHash;
    uint256 public latestProposalEta;
    uint8 public proposalState = DaoTreasuryTypes.PROPOSAL_NONE;
    address public proposer = address(0xCAFE);
    uint256 public votesFor = 1_000_000 ether;
    uint256 public votesAgainst;
    uint256 public quorum = 500_000 ether;
    uint256 public timelockDelay = 2 days;
    address public executor = address(0xE1EC);
    address public owner = address(0x0A11);
    address public guardian = address(0x600D);
    uint256 public multisigThreshold = 3;
    uint256 public multisigSignerCount = 5;
    bool public treasuryPaused;
    bool public governancePaused;
    address public responseExecutor;

    mapping(uint256 => bool) public proposalCanceled;
    mapping(uint256 => bool) public proposalExecuted;
    mapping(address => uint256) public allowanceOf;
    mapping(address => bool) public spenderAllowlisted;

    event TreasuryPaused(address indexed caller);
    event GovernancePaused(address indexed caller);
    event ProposalCanceled(uint256 indexed proposalId);
    event ApprovalRevoked(address indexed spender);

    error OnlyResponse();
    error Paused();
    error ProposalNotExecutable();

    constructor(address responseExecutor_) {
        responseExecutor = responseExecutor_;
        latestProposalEta = block.timestamp + timelockDelay;
    }

    function setResponseExecutor(address executor_) external {
        responseExecutor = executor_;
    }

    function setTreasuryValue(uint256 ethBalance, uint256 tokenBalance) external {
        treasuryEthBalance = ethBalance;
        treasuryTokenBalance = tokenBalance;
    }

    function queueLargeTransfer(uint256 proposalValue) external {
        latestProposalId++;
        latestProposalValue = proposalValue;
        latestProposalCalldataHash = keccak256(abi.encode("transfer", proposalValue));
        latestProposalEta = block.timestamp + timelockDelay;
        proposalState = DaoTreasuryTypes.PROPOSAL_QUEUED;
    }

    function setApproval(address spender, uint256 amount, bool allowlisted) external {
        allowanceOf[spender] = amount;
        spenderAllowlisted[spender] = allowlisted;
    }

    function reduceTimelockDelay(uint256 newDelay) external {
        timelockDelay = newDelay;
        latestProposalEta = block.timestamp + newDelay;
    }

    function changeExecutor(address executor_) external {
        executor = executor_;
    }

    function changeOwner(address owner_) external {
        owner = owner_;
    }

    function dropThreshold(uint256 newThreshold) external {
        multisigThreshold = newThreshold;
    }

    function executeProposal() external {
        if (treasuryPaused || governancePaused) revert Paused();
        if (proposalState != DaoTreasuryTypes.PROPOSAL_QUEUED || block.timestamp < latestProposalEta) {
            revert ProposalNotExecutable();
        }
        proposalExecuted[latestProposalId] = true;
        proposalState = DaoTreasuryTypes.PROPOSAL_EXECUTED;
        treasuryEthBalance = treasuryEthBalance > latestProposalValue ? treasuryEthBalance - latestProposalValue : 0;
    }

    function pauseTreasury(bytes calldata) external {
        if (msg.sender != responseExecutor) revert OnlyResponse();
        treasuryPaused = true;
        emit TreasuryPaused(msg.sender);
    }

    function pauseGovernance(bytes calldata) external {
        if (msg.sender != responseExecutor) revert OnlyResponse();
        governancePaused = true;
        emit GovernancePaused(msg.sender);
    }

    function cancelProposal(uint256 proposalId, bytes calldata) external {
        if (msg.sender != responseExecutor) revert OnlyResponse();
        proposalCanceled[proposalId] = true;
        proposalState = DaoTreasuryTypes.PROPOSAL_CANCELED;
        emit ProposalCanceled(proposalId);
    }

    function revokeApproval(address spender, bytes calldata) external {
        if (msg.sender != responseExecutor) revert OnlyResponse();
        allowanceOf[spender] = 0;
        emit ApprovalRevoked(spender);
    }

    function daoTreasuryMetrics() external view returns (DaoTreasuryTypes.Metrics memory) {
        return DaoTreasuryTypes.Metrics({
            treasuryEthBalance: treasuryEthBalance,
            treasuryTokenBalance: treasuryTokenBalance,
            totalTreasuryValue: treasuryEthBalance + treasuryTokenBalance,
            latestProposalId: latestProposalId,
            latestProposalTarget: latestProposalTarget,
            latestProposalValue: latestProposalValue,
            latestProposalCalldataHash: latestProposalCalldataHash,
            latestProposalEta: latestProposalEta,
            proposalState: proposalState,
            proposer: proposer,
            votesFor: votesFor,
            votesAgainst: votesAgainst,
            quorum: quorum,
            timelockDelay: timelockDelay,
            executor: executor,
            owner: owner,
            guardian: guardian,
            approvalAmount: allowanceOf[address(0xBEEF)],
            approvalSpender: address(0xBEEF),
            approvalSpenderAllowlisted: spenderAllowlisted[address(0xBEEF)],
            multisigThreshold: multisigThreshold,
            multisigSignerCount: multisigSignerCount,
            paused: treasuryPaused,
            proposalExecuted: proposalExecuted[latestProposalId],
            proposalCanceled: proposalCanceled[latestProposalId]
        });
    }
}
