// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "../src/DaoTreasuryDrainGuardTrap.sol";
import "../src/DaoTreasuryResponse.sol";
import "../src/DaoTreasuryMocks.sol";

interface Vm {
    function warp(uint256) external;
}

contract DaoTreasuryDrainGuardTrapTest {
    Vm internal constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    DaoTreasuryDrainGuardTrap internal trap;

    function setUp() public {
        trap = new DaoTreasuryDrainGuardTrap();
    }

    function testHealthySamplesDoNotTrigger() public {
        bytes[] memory data = _window(_base(103, 103), _base(102, 102), _base(101, 101));
        (bool respond,) = trap.shouldRespond(data);
        require(!respond, "healthy should not respond");
        (bool alert,) = trap.shouldAlert(data);
        require(!alert, "healthy should not alert");
    }

    function testLargeQueuedTransferTriggers() public {
        DaoTreasuryTypes.CollectOutput memory c = _base(103, 103);
        c.latestProposalValue = 250_000 ether;
        c.latestProposalEta = 200;
        c.proposalState = DaoTreasuryTypes.PROPOSAL_QUEUED;

        bytes[] memory data = _window(c, _base(102, 102), _base(101, 101));
        (bool respond, bytes memory payload) = trap.shouldRespond(data);
        require(respond, "large queued transfer should respond");
        DaoTreasuryTypes.Incident memory incident = trap.decodeAlertOutput(payload);
        require(
            (incident.reasonBitmap & DaoTreasuryTypes.REASON_LARGE_TREASURY_TRANSFER_QUEUED) != bytes32(0),
            "large queued transfer reason"
        );
    }

    function testLargeApprovalTriggers() public {
        DaoTreasuryTypes.CollectOutput memory c = _base(103, 103);
        c.approvalAmount = 200_000 ether;
        c.approvalSpenderAllowlisted = false;
        DaoTreasuryTypes.CollectOutput memory p = _base(102, 102);
        p.approvalAmount = 0;

        bytes[] memory data = _window(c, p, _base(101, 101));
        (bool respond, bytes memory payload) = trap.shouldRespond(data);
        require(respond, "large approval should respond");
        DaoTreasuryTypes.Incident memory incident = trap.decodeAlertOutput(payload);
        require(
            (incident.reasonBitmap & DaoTreasuryTypes.REASON_LARGE_TOKEN_APPROVAL) != bytes32(0),
            "large approval reason"
        );
    }

    function testTimelockExecutorOwnerThresholdAndBalanceShockTrigger() public {
        DaoTreasuryTypes.CollectOutput memory c = _base(103, 103);
        DaoTreasuryTypes.CollectOutput memory p = _base(102, 102);
        c.timelockDelay = 1 hours;
        c.latestProposalValue = 1 ether;
        p.timelockDelay = 2 days;
        c.executor = address(0xBAD1);
        c.owner = address(0xBAD2);
        c.multisigThreshold = 1;
        p.multisigThreshold = 3;
        c.totalTreasuryValue = 800_000 ether;
        p.totalTreasuryValue = 1_000_000 ether;

        bytes[] memory data = _window(c, p, _base(101, 101));
        (bool respond, bytes memory payload) = trap.shouldRespond(data);
        require(respond, "compound governance risk should respond");
        DaoTreasuryTypes.Incident memory incident = trap.decodeAlertOutput(payload);
        require((incident.reasonBitmap & DaoTreasuryTypes.REASON_TIMELOCK_DELAY_REDUCED) != bytes32(0), "delay");
        require((incident.reasonBitmap & DaoTreasuryTypes.REASON_EXECUTOR_CHANGED) != bytes32(0), "executor");
        require((incident.reasonBitmap & DaoTreasuryTypes.REASON_OWNER_CHANGED) != bytes32(0), "owner");
        require((incident.reasonBitmap & DaoTreasuryTypes.REASON_MULTISIG_THRESHOLD_DROPPED) != bytes32(0), "threshold");
        require((incident.reasonBitmap & DaoTreasuryTypes.REASON_TREASURY_BALANCE_SHOCK) != bytes32(0), "shock");
    }

    function testMalformedCanonicalLengthBadBoolDoesNotRevert() public {
        bytes memory sample = new bytes(33 * 32);
        assembly {
            mstore(add(sample, 32), 1)
            mstore(add(sample, add(32, mul(27, 32))), 2)
            mstore(add(sample, add(32, mul(30, 32))), 3)
            mstore(add(sample, add(32, mul(31, 32))), 4)
            mstore(add(sample, add(32, mul(32, 32))), 5)
        }
        bytes[] memory data = new bytes[](3);
        data[0] = sample;
        data[1] = sample;
        data[2] = sample;

        (bool respond,) = trap.shouldRespond(data);
        require(!respond, "malformed canonical length should not respond");
        (bool alert, bytes memory payload) = trap.shouldAlert(data);
        require(alert, "malformed canonical length should alert");
        DaoTreasuryTypes.Incident memory incident = trap.decodeAlertOutput(payload);
        require(incident.reasonBitmap != bytes32(0), "reason expected");
    }

    function testOversizedWindowAlertsButDoesNotRespond() public {
        bytes[] memory data = new bytes[](4);
        data[0] = _encode(_base(104, 104));
        data[1] = _encode(_base(103, 103));
        data[2] = _encode(_base(102, 102));
        data[3] = _encode(_base(101, 101));
        (bool respond,) = trap.shouldRespond(data);
        require(!respond, "oversized window must not respond");
        (bool alert, bytes memory payload) = trap.shouldAlert(data);
        require(alert, "oversized window should alert");
        DaoTreasuryTypes.Incident memory incident = trap.decodeAlertOutput(payload);
        require(
            (incident.reasonBitmap & DaoTreasuryTypes.REASON_INVALID_SAMPLE_WINDOW) != bytes32(0),
            "invalid sample window"
        );
    }

    function testResponseCancelsProposalRevokesApprovalAndPauses() public {
        DaoTreasuryRegistryMock registry = new DaoTreasuryRegistryMock();
        DaoTreasuryResponse response = new DaoTreasuryResponse(address(registry), address(this), 0);
        DaoTreasuryMock treasury = new DaoTreasuryMock(address(response));
        registry.setMonitoredTreasury(address(treasury));
        registry.setResponseExecutor(address(response));

        treasury.queueLargeTransfer(250_000 ether);
        treasury.setApproval(address(0xBEEF), 250_000 ether, false);

        DaoTreasuryTypes.Incident memory incident = DaoTreasuryTypes.Incident({
            invariantId: DaoTreasuryTypes.INVARIANT_ID,
            environmentId: registry.environmentId(),
            treasury: address(treasury),
            blockNumber: block.number,
            totalTreasuryValue: 1_000_000 ether,
            latestProposalId: treasury.latestProposalId(),
            latestProposalTarget: treasury.latestProposalTarget(),
            latestProposalValue: 250_000 ether,
            latestProposalEta: block.timestamp + 2 days,
            approvalSpender: address(0xBEEF),
            approvalAmount: 250_000 ether,
            executor: treasury.executor(),
            owner: treasury.owner(),
            timelockDelay: treasury.timelockDelay(),
            reasonBitmap: DaoTreasuryTypes.REASON_LARGE_TREASURY_TRANSFER_QUEUED |
                DaoTreasuryTypes.REASON_LARGE_TOKEN_APPROVAL,
            extraData: ""
        });

        response.handleIncident(incident);
        require(treasury.treasuryPaused(), "treasury paused");
        require(treasury.proposalCanceled(treasury.latestProposalId()), "proposal canceled");
        require(treasury.allowanceOf(address(0xBEEF)) == 0, "approval revoked");

        vm.warp(block.timestamp + 3 days);
        bool reverted;
        try treasury.executeProposal() {} catch {
            reverted = true;
        }
        require(reverted, "execution must be blocked");
    }

    function _window(
        DaoTreasuryTypes.CollectOutput memory current,
        DaoTreasuryTypes.CollectOutput memory previous,
        DaoTreasuryTypes.CollectOutput memory oldest
    ) internal pure returns (bytes[] memory data) {
        data = new bytes[](3);
        data[0] = _encode(current);
        data[1] = _encode(previous);
        data[2] = _encode(oldest);
    }

    function _base(uint256 blockNumber, uint256 blockTimestamp)
        internal
        pure
        returns (DaoTreasuryTypes.CollectOutput memory out)
    {
        out = DaoTreasuryTypes.CollectOutput({
            schemaVersion: 1,
            status: DaoTreasuryTypes.STATUS_OK,
            invariantId: DaoTreasuryTypes.INVARIANT_ID,
            environmentId: keccak256("test-env"),
            registry: address(0xA11CE),
            treasury: address(0xDA0),
            blockNumber: blockNumber,
            blockTimestamp: blockTimestamp,
            treasuryEthBalance: 1_000 ether,
            treasuryTokenBalance: 999_000 ether,
            totalTreasuryValue: 1_000_000 ether,
            latestProposalId: 1,
            latestProposalTarget: address(0xD00D),
            latestProposalValue: 0,
            latestProposalCalldataHash: bytes32(0),
            latestProposalEta: 0,
            proposalState: DaoTreasuryTypes.PROPOSAL_NONE,
            proposer: address(0xCAFE),
            votesFor: 1_000_000 ether,
            votesAgainst: 0,
            quorum: 500_000 ether,
            timelockDelay: 2 days,
            executor: address(0xE1EC),
            owner: address(0x0A11),
            guardian: address(0x600D),
            approvalAmount: 0,
            approvalSpender: address(0xBEEF),
            approvalSpenderAllowlisted: false,
            multisigThreshold: 3,
            multisigSignerCount: 5,
            paused: false,
            proposalExecuted: false,
            proposalCanceled: false
        });
    }

    function _encode(DaoTreasuryTypes.CollectOutput memory out) internal pure returns (bytes memory) {
        return abi.encode(out);
    }
}

