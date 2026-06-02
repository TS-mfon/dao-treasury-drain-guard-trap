// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "./DaoTreasuryDeployConfig.sol";
import "./DaoTreasuryTypes.sol";

interface IDaoTreasuryEmergency {
    function pauseTreasury(bytes calldata incident) external;
    function pauseGovernance(bytes calldata incident) external;
    function cancelProposal(uint256 proposalId, bytes calldata incident) external;
    function revokeApproval(address spender, bytes calldata incident) external;
    function treasuryPaused() external view returns (bool);
    function proposalCanceled(uint256 proposalId) external view returns (bool);
    function allowanceOf(address spender) external view returns (uint256);
}

interface IDaoTreasuryResponseRegistry {
    function active() external view returns (bool);
    function environmentId() external view returns (bytes32);
    function monitoredTreasury() external view returns (address);
    function responseExecutor() external view returns (address);
}

contract DaoTreasuryResponse {
    bytes32 public constant ACTIONABLE_REASONS =
        DaoTreasuryTypes.REASON_LARGE_TREASURY_TRANSFER_QUEUED |
        DaoTreasuryTypes.REASON_LARGE_TOKEN_APPROVAL |
        DaoTreasuryTypes.REASON_TIMELOCK_DELAY_REDUCED |
        DaoTreasuryTypes.REASON_EXECUTOR_CHANGED |
        DaoTreasuryTypes.REASON_OWNER_CHANGED |
        DaoTreasuryTypes.REASON_MULTISIG_THRESHOLD_DROPPED |
        DaoTreasuryTypes.REASON_TREASURY_BALANCE_SHOCK;

    IDaoTreasuryResponseRegistry public immutable REGISTRY;
    address public immutable DROSERA_CALLER;
    uint256 public immutable cooldownBlocks;

    mapping(bytes32 => bool) public handledIncident;
    uint256 public lastResponseBlock;

    event TreasuryDrainContained(address indexed treasury, bytes32 reasonBitmap, uint256 proposalId);

    error OnlyDrosera();
    error RegistryInactive();
    error WrongEnvironment();
    error WrongTreasury();
    error WrongExecutor();
    error NonActionableIncident();
    error CooldownActive();
    error DuplicateIncident();
    error TargetHasNoCode();
    error ContainmentDidNotTakeEffect();

    constructor(address registry_, address droseraCaller_, uint256 cooldownBlocks_) {
        REGISTRY = IDaoTreasuryResponseRegistry(registry_);
        DROSERA_CALLER = droseraCaller_;
        cooldownBlocks = cooldownBlocks_;
    }

    function handleIncident(DaoTreasuryTypes.Incident calldata incident) external {
        if (msg.sender != DROSERA_CALLER && msg.sender != DaoTreasuryDeployConfig.DROSERA_CALLER) revert OnlyDrosera();
        if (!REGISTRY.active()) revert RegistryInactive();
        if (incident.invariantId != DaoTreasuryTypes.INVARIANT_ID) revert WrongEnvironment();
        if (incident.environmentId != REGISTRY.environmentId()) revert WrongEnvironment();
        if (incident.treasury != REGISTRY.monitoredTreasury()) revert WrongTreasury();
        if (address(this) != REGISTRY.responseExecutor()) revert WrongExecutor();
        if ((incident.reasonBitmap & ACTIONABLE_REASONS) == bytes32(0)) revert NonActionableIncident();
        if (block.number <= lastResponseBlock + cooldownBlocks) revert CooldownActive();
        if (incident.treasury.code.length == 0) revert TargetHasNoCode();

        bytes32 incidentHash = keccak256(abi.encode(incident));
        if (handledIncident[incidentHash]) revert DuplicateIncident();
        handledIncident[incidentHash] = true;
        lastResponseBlock = block.number;

        bytes memory payload = abi.encode(incident);
        IDaoTreasuryEmergency emergency = IDaoTreasuryEmergency(incident.treasury);

        if ((incident.reasonBitmap & DaoTreasuryTypes.REASON_LARGE_TREASURY_TRANSFER_QUEUED) != bytes32(0)) {
            emergency.cancelProposal(incident.latestProposalId, payload);
        }
        if ((incident.reasonBitmap & DaoTreasuryTypes.REASON_LARGE_TOKEN_APPROVAL) != bytes32(0)) {
            emergency.revokeApproval(incident.approvalSpender, payload);
        }

        emergency.pauseTreasury(payload);
        if (
            (incident.reasonBitmap &
                (DaoTreasuryTypes.REASON_TIMELOCK_DELAY_REDUCED |
                    DaoTreasuryTypes.REASON_EXECUTOR_CHANGED |
                    DaoTreasuryTypes.REASON_OWNER_CHANGED |
                    DaoTreasuryTypes.REASON_MULTISIG_THRESHOLD_DROPPED)) != bytes32(0)
        ) {
            emergency.pauseGovernance(payload);
        }

        if (!emergency.treasuryPaused()) revert ContainmentDidNotTakeEffect();
        if (
            (incident.reasonBitmap & DaoTreasuryTypes.REASON_LARGE_TREASURY_TRANSFER_QUEUED) != bytes32(0) &&
            !emergency.proposalCanceled(incident.latestProposalId)
        ) {
            revert ContainmentDidNotTakeEffect();
        }
        if (
            (incident.reasonBitmap & DaoTreasuryTypes.REASON_LARGE_TOKEN_APPROVAL) != bytes32(0) &&
            emergency.allowanceOf(incident.approvalSpender) != 0
        ) {
            revert ContainmentDidNotTakeEffect();
        }

        emit TreasuryDrainContained(incident.treasury, incident.reasonBitmap, incident.latestProposalId);
    }
}

