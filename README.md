# DAO Treasury Drain Guard Trap

Drosera trap for DAO treasuries, governance executors, timelocks, and treasury modules.

The trap watches the pre-drain surface, not only the final balance drop. It detects large queued transfers, dangerous approvals, timelock delay reduction, executor and owner changes, multisig threshold drops, and balance shocks.

## Security Model

`shouldRespond()` only returns incidents for actionable treasury risk:

- `REASON_LARGE_TREASURY_TRANSFER_QUEUED`
- `REASON_LARGE_TOKEN_APPROVAL`
- `REASON_TIMELOCK_DELAY_REDUCED`
- `REASON_EXECUTOR_CHANGED`
- `REASON_OWNER_CHANGED`
- `REASON_MULTISIG_THRESHOLD_DROPPED`
- `REASON_TREASURY_BALANCE_SHOCK`

Operational failures such as malformed samples, inactive registry, target missing, metrics failure, invalid metrics, or already paused state are exposed through `shouldAlert()` and do not trigger the response path.

## Hardening Choices

- Manual fixed-word decoder. Same-length malformed ABI samples with non-canonical `uint8` or `bool` fields cannot revert trap evaluation.
- Exact `REQUIRED_SAMPLES = 3` window. Longer or shorter windows are rejected so the Solidity invariant matches `block_sample_size`.
- Stable alert payloads. Every alert path returns `abi.encode(DaoTreasuryTypes.Incident)`.
- Response validation checks Drosera caller, invariant, environment, treasury target, response executor, actionable reasons, cooldown, duplicate incident hash, and target code.
- Response verifies containment: treasury pause, proposal cancellation when applicable, and approval revocation when applicable.

## Containment

The response contract can:

- cancel the queued proposal
- revoke the dangerous approval
- pause treasury execution
- pause governance for privilege or timelock anomalies

The mock demonstrates that a queued drain cannot execute after containment.

## Test

```bash
forge test
```

