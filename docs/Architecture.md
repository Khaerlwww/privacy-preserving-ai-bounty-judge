# Architecture

## Repository Architecture Summary

This repository now has two compatible tracks.

### Required Track — Commit-Reveal

File: `hardhat/contracts/AIJudge.sol`

```text
Owner creates bounty
↓
submitCommitment(bountyId, commitment)
↓
commitments stored on-chain
↓
submission closes
↓
revealAnswer(bountyId, answer, salt)
↓
contract verifies keccak256(answer, salt, msg.sender, bountyId)
↓
judgeAll(bountyId, llmInput) with all valid revealed answers in one batch
↓
finalizeWinner(bountyId, winnerIndex)
```

Required Track plaintext exists on-chain only after reveal. The contract preserves every required function name and test path.

### Advanced Track — Ritual TEE Hidden Submissions

Files:

- `hardhat/contracts/interfaces/IRitualJudgeAdapter.sol`
- `hardhat/contracts/EncryptedSubmissionRegistry.sol`
- `hardhat/contracts/AdvancedJudgingCoordinator.sol`
- `hardhat/contracts/MockRitualTEE.sol`

```text
Participant
↓
Encrypt answer client-side
↓
Encrypted payload storage
↓
submitEncryptedReference()
↓
EncryptedSubmissionRegistry stores metadata only
↓
requestBatchJudging()
↓
IRitualJudgeAdapter / Ritual TEE
↓
TEE decrypts privately
↓
Batch LLM judging
↓
receiveRitualJudgingResult()
↓
Owner finalizeWinner()
```

## Contract Responsibilities

| Contract | Responsibility | Plaintext stored? |
|---|---|---:|
| `AIJudge` | Required Track commit-reveal and public post-reveal judging | Only after reveal, as required |
| `EncryptedSubmissionRegistry` | Advanced encrypted submission metadata and bundle hash computation | No |
| `AdvancedJudgingCoordinator` | Advanced bounty lifecycle, reward escrow, adapter callback, finalization | No |
| `IRitualJudgeAdapter` | Interface between coordinator and TEE/oracle/mock | No |
| `MockRitualTEE` | Local mock for batch judging callback | No |

## Advanced Storage Boundary

Advanced Track on-chain state stores only:

```text
bountyId
participant
commitment
encryptedSubmissionReference
submissionHash
submissionStatus
winner
revealedBundleHash
revealedBundleReference
rankingHash / rankingReference
summaryHash / summaryReference
```

It does not store plaintext answers, decrypted prompts, salts, or full reveal bundles.

## Dependency Injection

`AdvancedJudgingCoordinator` receives `IRitualJudgeAdapter` in its constructor. This allows the same coordinator architecture to work with:

- `MockRitualTEE` in local Foundry tests;
- a future Ritual TEE adapter;
- an oracle adapter that verifies TEE attestation before calling back.

The registry is deployed by the coordinator and accepts writes only from that coordinator, which keeps submission storage isolated from reward/finalization logic.

## Batch Judging Architecture

The coordinator asks the registry for one `encryptedBundleHash` over the ordered submission set. It then calls:

```solidity
ritualJudgeAdapter.requestBatchJudging(bountyId, encryptedBundleHash, submissionCount)
```

This forces the adapter/TEE flow to treat all submissions as one batch and gives the final result a stable bundle commitment.

## Human Finalization

The adapter callback records the AI/TEE recommendation but does not pay. The owner reviews `revealedBundleReference`, `rankingReference`, `summaryReference`, their hashes, and any off-chain attestation before calling `finalizeWinner()`.
