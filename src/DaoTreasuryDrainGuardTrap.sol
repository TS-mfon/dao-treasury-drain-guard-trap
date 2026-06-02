// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "./ITrap.sol";
import "./DaoTreasuryDeployConfig.sol";
import "./DaoTreasuryTypes.sol";

interface IDaoTreasuryRegistry {
    function active() external view returns (bool);
    function environmentId() external view returns (bytes32);
    function monitoredTreasury() external view returns (address);
    function responseExecutor() external view returns (address);
}

interface IDaoTreasuryMetrics {
    function daoTreasuryMetrics() external view returns (DaoTreasuryTypes.Metrics memory);
}

contract DaoTreasuryDrainGuardTrap is ITrap {
    uint8 public constant SCHEMA_VERSION = 1;
    uint256 public constant REQUIRED_SAMPLES = 3;
    uint256 public constant COLLECT_OUTPUT_ENCODED_SIZE = 33 * 32;
    uint256 public constant MAX_BLOCK_GAP = 25;
    uint256 public constant BPS = 10_000;
    uint256 public constant LARGE_TRANSFER_BPS = 1_000;
    uint256 public constant BALANCE_SHOCK_BPS = 1_500;
    uint256 public constant LARGE_APPROVAL_THRESHOLD = 100_000 ether;

    bytes32 public constant RESPONSE_REASONS =
        DaoTreasuryTypes.REASON_LARGE_TREASURY_TRANSFER_QUEUED |
        DaoTreasuryTypes.REASON_LARGE_TOKEN_APPROVAL |
        DaoTreasuryTypes.REASON_TIMELOCK_DELAY_REDUCED |
        DaoTreasuryTypes.REASON_EXECUTOR_CHANGED |
        DaoTreasuryTypes.REASON_OWNER_CHANGED |
        DaoTreasuryTypes.REASON_MULTISIG_THRESHOLD_DROPPED |
        DaoTreasuryTypes.REASON_TREASURY_BALANCE_SHOCK;

    function collect() external view returns (bytes memory) {
        address registry = DaoTreasuryDeployConfig.REGISTRY;
        if (registry == address(0)) {
            return _encodeStatus(DaoTreasuryTypes.STATUS_TARGET_MISSING, bytes32(0), registry, address(0), _emptyMetrics());
        }

        (bool registryOk, bool active, bytes32 environmentId, address treasury) = _readRegistry(registry);
        if (!registryOk) {
            return _encodeStatus(DaoTreasuryTypes.STATUS_METRICS_CALL_FAILED, bytes32(0), registry, address(0), _emptyMetrics());
        }
        if (!active) {
            return _encodeStatus(DaoTreasuryTypes.STATUS_REGISTRY_INACTIVE, environmentId, registry, treasury, _emptyMetrics());
        }
        if (treasury == address(0)) {
            return _encodeStatus(DaoTreasuryTypes.STATUS_TARGET_MISSING, environmentId, registry, treasury, _emptyMetrics());
        }

        try IDaoTreasuryMetrics(treasury).daoTreasuryMetrics() returns (DaoTreasuryTypes.Metrics memory metrics) {
            uint8 status = metrics.paused ? DaoTreasuryTypes.STATUS_ALREADY_PAUSED : DaoTreasuryTypes.STATUS_OK;
            if (metrics.totalTreasuryValue < metrics.treasuryEthBalance + metrics.treasuryTokenBalance) {
                status = DaoTreasuryTypes.STATUS_INVALID_METRICS;
            }
            return _encodeStatus(status, environmentId, registry, treasury, metrics);
        } catch {
            return _encodeStatus(DaoTreasuryTypes.STATUS_METRICS_CALL_FAILED, environmentId, registry, treasury, _emptyMetrics());
        }
    }

    function shouldRespond(bytes[] calldata data) external pure returns (bool, bytes memory) {
        if (data.length != REQUIRED_SAMPLES) return (false, bytes(""));
        if (!_validEncodedSamples(data)) return (false, bytes(""));

        (bool currentOk, DaoTreasuryTypes.CollectOutput memory current) = _decodeCollectOutput(data[0]);
        if (!currentOk || !_validWindow(data)) return (false, bytes(""));
        if (current.schemaVersion != SCHEMA_VERSION || current.invariantId != DaoTreasuryTypes.INVARIANT_ID) {
            return (false, bytes(""));
        }
        if (current.paused) return (false, bytes(""));

        (bool previousOk, DaoTreasuryTypes.CollectOutput memory previous) = _decodeCollectOutput(data[1]);
        if (!previousOk) return (false, bytes(""));

        bytes32 reasons = _criticalReasons(current, previous);
        if ((reasons & RESPONSE_REASONS) == bytes32(0)) return (false, bytes(""));
        return _incident(DaoTreasuryTypes.SEVERITY_CRITICAL, reasons, current);
    }

    function shouldAlert(bytes[] calldata data) external pure returns (bool, bytes memory) {
        if (data.length != REQUIRED_SAMPLES) {
            return _syntheticAlert(DaoTreasuryTypes.REASON_INVALID_SAMPLE_WINDOW, DaoTreasuryTypes.STATUS_INVALID_METRICS);
        }
        if (!_validEncodedSamples(data)) {
            return _syntheticAlert(DaoTreasuryTypes.REASON_INVALID_METRICS, DaoTreasuryTypes.STATUS_INVALID_METRICS);
        }

        (bool currentOk, DaoTreasuryTypes.CollectOutput memory current) = _decodeCollectOutput(data[0]);
        if (!currentOk) {
            return _syntheticAlert(DaoTreasuryTypes.REASON_INVALID_METRICS, DaoTreasuryTypes.STATUS_INVALID_METRICS);
        }

        bytes32 reasons;
        if (!_validWindow(data)) reasons |= DaoTreasuryTypes.REASON_INVALID_SAMPLE_WINDOW;
        if (current.schemaVersion != SCHEMA_VERSION || current.invariantId != DaoTreasuryTypes.INVARIANT_ID) {
            reasons |= DaoTreasuryTypes.REASON_INVALID_METRICS;
        }
        if (current.status == DaoTreasuryTypes.STATUS_REGISTRY_INACTIVE) reasons |= DaoTreasuryTypes.REASON_REGISTRY_INACTIVE;
        if (current.status == DaoTreasuryTypes.STATUS_TARGET_MISSING) reasons |= DaoTreasuryTypes.REASON_TARGET_MISSING;
        if (current.status == DaoTreasuryTypes.STATUS_METRICS_CALL_FAILED) reasons |= DaoTreasuryTypes.REASON_METRICS_FAILED;
        if (current.status == DaoTreasuryTypes.STATUS_INVALID_METRICS) reasons |= DaoTreasuryTypes.REASON_INVALID_METRICS;
        if (current.status == DaoTreasuryTypes.STATUS_ALREADY_PAUSED || current.paused) reasons |= DaoTreasuryTypes.REASON_ALREADY_PAUSED;

        (bool previousOk, DaoTreasuryTypes.CollectOutput memory previous) = _decodeCollectOutput(data[1]);
        if (previousOk) reasons |= _criticalReasons(current, previous);

        if (reasons == bytes32(0)) return (false, bytes(""));
        return _incident(DaoTreasuryTypes.SEVERITY_WARNING, reasons, current);
    }

    function decodeAlertOutput(bytes calldata data) external pure returns (DaoTreasuryTypes.Incident memory) {
        return abi.decode(data, (DaoTreasuryTypes.Incident));
    }

    function _criticalReasons(
        DaoTreasuryTypes.CollectOutput memory current,
        DaoTreasuryTypes.CollectOutput memory previous
    ) internal pure returns (bytes32 reasons) {
        if (
            current.proposalState == DaoTreasuryTypes.PROPOSAL_QUEUED &&
            !current.proposalExecuted &&
            !current.proposalCanceled &&
            current.latestProposalEta > current.blockTimestamp &&
            current.totalTreasuryValue > 0 &&
            current.latestProposalValue * BPS >= current.totalTreasuryValue * LARGE_TRANSFER_BPS
        ) {
            reasons |= DaoTreasuryTypes.REASON_LARGE_TREASURY_TRANSFER_QUEUED;
        }

        if (
            current.approvalAmount > previous.approvalAmount &&
            current.approvalAmount >= LARGE_APPROVAL_THRESHOLD &&
            !current.approvalSpenderAllowlisted
        ) {
            reasons |= DaoTreasuryTypes.REASON_LARGE_TOKEN_APPROVAL;
        }

        if (current.timelockDelay < previous.timelockDelay && current.latestProposalValue > 0) {
            reasons |= DaoTreasuryTypes.REASON_TIMELOCK_DELAY_REDUCED;
        }
        if (current.executor != previous.executor) reasons |= DaoTreasuryTypes.REASON_EXECUTOR_CHANGED;
        if (current.owner != previous.owner) reasons |= DaoTreasuryTypes.REASON_OWNER_CHANGED;
        if (current.multisigThreshold < previous.multisigThreshold) {
            reasons |= DaoTreasuryTypes.REASON_MULTISIG_THRESHOLD_DROPPED;
        }
        if (
            previous.totalTreasuryValue > current.totalTreasuryValue &&
            (previous.totalTreasuryValue - current.totalTreasuryValue) * BPS >=
            previous.totalTreasuryValue * BALANCE_SHOCK_BPS
        ) {
            reasons |= DaoTreasuryTypes.REASON_TREASURY_BALANCE_SHOCK;
        }
    }

    function _validWindow(bytes[] calldata data) internal pure returns (bool) {
        (bool previousOk, DaoTreasuryTypes.CollectOutput memory previous) = _decodeCollectOutput(data[0]);
        if (!previousOk) return false;
        for (uint256 i = 1; i < data.length; i++) {
            (bool sampleOk, DaoTreasuryTypes.CollectOutput memory sample) = _decodeCollectOutput(data[i]);
            if (!sampleOk) return false;
            if (sample.schemaVersion != SCHEMA_VERSION) return false;
            if (sample.environmentId != previous.environmentId) return false;
            if (sample.treasury != previous.treasury) return false;
            if (previous.blockNumber <= sample.blockNumber) return false;
            if (previous.blockNumber - sample.blockNumber > MAX_BLOCK_GAP) return false;
            previous = sample;
        }
        return true;
    }

    function _validEncodedSamples(bytes[] calldata data) internal pure returns (bool) {
        for (uint256 i = 0; i < data.length; i++) {
            if (data[i].length != COLLECT_OUTPUT_ENCODED_SIZE) return false;
        }
        return true;
    }

    function _decodeCollectOutput(bytes calldata raw)
        internal
        pure
        returns (bool ok, DaoTreasuryTypes.CollectOutput memory out)
    {
        if (raw.length != COLLECT_OUTPUT_ENCODED_SIZE) return (false, out);
        out.schemaVersion = uint8(_uintAt(raw, 0));
        out.status = uint8(_uintAt(raw, 1));
        out.invariantId = _bytes32At(raw, 2);
        out.environmentId = _bytes32At(raw, 3);
        out.registry = _addressAt(raw, 4);
        out.treasury = _addressAt(raw, 5);
        out.blockNumber = _uintAt(raw, 6);
        out.blockTimestamp = _uintAt(raw, 7);
        out.treasuryEthBalance = _uintAt(raw, 8);
        out.treasuryTokenBalance = _uintAt(raw, 9);
        out.totalTreasuryValue = _uintAt(raw, 10);
        out.latestProposalId = _uintAt(raw, 11);
        out.latestProposalTarget = _addressAt(raw, 12);
        out.latestProposalValue = _uintAt(raw, 13);
        out.latestProposalCalldataHash = _bytes32At(raw, 14);
        out.latestProposalEta = _uintAt(raw, 15);
        out.proposalState = uint8(_uintAt(raw, 16));
        out.proposer = _addressAt(raw, 17);
        out.votesFor = _uintAt(raw, 18);
        out.votesAgainst = _uintAt(raw, 19);
        out.quorum = _uintAt(raw, 20);
        out.timelockDelay = _uintAt(raw, 21);
        out.executor = _addressAt(raw, 22);
        out.owner = _addressAt(raw, 23);
        out.guardian = _addressAt(raw, 24);
        out.approvalAmount = _uintAt(raw, 25);
        out.approvalSpender = _addressAt(raw, 26);
        out.approvalSpenderAllowlisted = _uintAt(raw, 27) != 0;
        out.multisigThreshold = _uintAt(raw, 28);
        out.multisigSignerCount = _uintAt(raw, 29);
        out.paused = _uintAt(raw, 30) != 0;
        out.proposalExecuted = _uintAt(raw, 31) != 0;
        out.proposalCanceled = _uintAt(raw, 32) != 0;
        return (true, out);
    }

    function _wordAt(bytes calldata raw, uint256 index) internal pure returns (bytes32 word) {
        assembly {
            word := calldataload(add(raw.offset, mul(index, 32)))
        }
    }

    function _uintAt(bytes calldata raw, uint256 index) internal pure returns (uint256) {
        return uint256(_wordAt(raw, index));
    }

    function _bytes32At(bytes calldata raw, uint256 index) internal pure returns (bytes32) {
        return _wordAt(raw, index);
    }

    function _addressAt(bytes calldata raw, uint256 index) internal pure returns (address) {
        return address(uint160(uint256(_wordAt(raw, index))));
    }

    function _incident(
        uint8 severity,
        bytes32 reasons,
        DaoTreasuryTypes.CollectOutput memory current
    ) internal pure returns (bool, bytes memory) {
        return (
            true,
            abi.encode(
                DaoTreasuryTypes.Incident({
                    invariantId: DaoTreasuryTypes.INVARIANT_ID,
                    environmentId: current.environmentId,
                    treasury: current.treasury,
                    blockNumber: current.blockNumber,
                    totalTreasuryValue: current.totalTreasuryValue,
                    latestProposalId: current.latestProposalId,
                    latestProposalTarget: current.latestProposalTarget,
                    latestProposalValue: current.latestProposalValue,
                    latestProposalEta: current.latestProposalEta,
                    approvalSpender: current.approvalSpender,
                    approvalAmount: current.approvalAmount,
                    executor: current.executor,
                    owner: current.owner,
                    timelockDelay: current.timelockDelay,
                    reasonBitmap: reasons,
                    extraData: abi.encode(severity, current.status)
                })
            )
        );
    }

    function _syntheticAlert(bytes32 reasons, uint8 status) internal pure returns (bool, bytes memory) {
        return (
            true,
            abi.encode(
                DaoTreasuryTypes.Incident({
                    invariantId: DaoTreasuryTypes.INVARIANT_ID,
                    environmentId: bytes32(0),
                    treasury: address(0),
                    blockNumber: 0,
                    totalTreasuryValue: 0,
                    latestProposalId: 0,
                    latestProposalTarget: address(0),
                    latestProposalValue: 0,
                    latestProposalEta: 0,
                    approvalSpender: address(0),
                    approvalAmount: 0,
                    executor: address(0),
                    owner: address(0),
                    timelockDelay: 0,
                    reasonBitmap: reasons,
                    extraData: abi.encode(DaoTreasuryTypes.SEVERITY_WARNING, status)
                })
            )
        );
    }

    function _encodeStatus(
        uint8 status,
        bytes32 environmentId,
        address registry,
        address treasury,
        DaoTreasuryTypes.Metrics memory metrics
    ) internal view returns (bytes memory) {
        return abi.encode(
            DaoTreasuryTypes.CollectOutput({
                schemaVersion: SCHEMA_VERSION,
                status: status,
                invariantId: DaoTreasuryTypes.INVARIANT_ID,
                environmentId: environmentId,
                registry: registry,
                treasury: treasury,
                blockNumber: block.number,
                blockTimestamp: block.timestamp,
                treasuryEthBalance: metrics.treasuryEthBalance,
                treasuryTokenBalance: metrics.treasuryTokenBalance,
                totalTreasuryValue: metrics.totalTreasuryValue,
                latestProposalId: metrics.latestProposalId,
                latestProposalTarget: metrics.latestProposalTarget,
                latestProposalValue: metrics.latestProposalValue,
                latestProposalCalldataHash: metrics.latestProposalCalldataHash,
                latestProposalEta: metrics.latestProposalEta,
                proposalState: metrics.proposalState,
                proposer: metrics.proposer,
                votesFor: metrics.votesFor,
                votesAgainst: metrics.votesAgainst,
                quorum: metrics.quorum,
                timelockDelay: metrics.timelockDelay,
                executor: metrics.executor,
                owner: metrics.owner,
                guardian: metrics.guardian,
                approvalAmount: metrics.approvalAmount,
                approvalSpender: metrics.approvalSpender,
                approvalSpenderAllowlisted: metrics.approvalSpenderAllowlisted,
                multisigThreshold: metrics.multisigThreshold,
                multisigSignerCount: metrics.multisigSignerCount,
                paused: metrics.paused,
                proposalExecuted: metrics.proposalExecuted,
                proposalCanceled: metrics.proposalCanceled
            })
        );
    }

    function _readRegistry(address registry)
        internal
        view
        returns (bool ok, bool active, bytes32 environmentId, address treasury)
    {
        try IDaoTreasuryRegistry(registry).active() returns (bool value) {
            active = value;
        } catch {
            return (false, false, bytes32(0), address(0));
        }
        try IDaoTreasuryRegistry(registry).environmentId() returns (bytes32 value) {
            environmentId = value;
        } catch {
            return (false, false, bytes32(0), address(0));
        }
        try IDaoTreasuryRegistry(registry).monitoredTreasury() returns (address value) {
            treasury = value;
        } catch {
            return (false, false, bytes32(0), address(0));
        }
        return (true, active, environmentId, treasury);
    }

    function _emptyMetrics() internal pure returns (DaoTreasuryTypes.Metrics memory) {
        return DaoTreasuryTypes.Metrics({
            treasuryEthBalance: 0,
            treasuryTokenBalance: 0,
            totalTreasuryValue: 0,
            latestProposalId: 0,
            latestProposalTarget: address(0),
            latestProposalValue: 0,
            latestProposalCalldataHash: bytes32(0),
            latestProposalEta: 0,
            proposalState: DaoTreasuryTypes.PROPOSAL_NONE,
            proposer: address(0),
            votesFor: 0,
            votesAgainst: 0,
            quorum: 0,
            timelockDelay: 0,
            executor: address(0),
            owner: address(0),
            guardian: address(0),
            approvalAmount: 0,
            approvalSpender: address(0),
            approvalSpenderAllowlisted: false,
            multisigThreshold: 0,
            multisigSignerCount: 0,
            paused: false,
            proposalExecuted: false,
            proposalCanceled: false
        });
    }
}

