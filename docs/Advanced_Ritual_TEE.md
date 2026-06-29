# Advanced Track — Ritual Native Privacy-Preserving AI Bounty Judge

This document follows the official homework Advanced Track: participants submit encrypted answer references, the contract never stores plaintext, Ritual TEE decrypts privately, the LLM judges all submissions in one batch, and the human owner explicitly finalizes the winner.

## Implemented Components

| Component | File | Role |
|---|---|---|
| Required commit-reveal | `hardhat/contracts/AIJudge.sol` | Required Track; keeps existing `submitCommitment → revealAnswer → judgeAll → finalizeWinner` lifecycle. |
| Adapter interface | `hardhat/contracts/interfaces/IRitualJudgeAdapter.sol` | Minimal dependency-injected interface for Ritual TEE / oracle / mock adapters. |
| Mock TEE adapter | `hardhat/contracts/MockRitualTEE.sol` | Local fallback adapter; records a single batch request and submits hash/reference-only result callbacks. |
| Submission registry | `hardhat/contracts/EncryptedSubmissionRegistry.sol` | Stores encrypted submission metadata only: participant, commitment, reference, hash, status. |
| Advanced coordinator | `hardhat/contracts/AdvancedJudgingCoordinator.sol` | Owns advanced bounty lifecycle, reward escrow, bundle hash verification, adapter callback, and owner finalization. |

## Architecture Diagram

```text
Participant client
  |
  | 1. write answer + salt locally
  | 2. commitment = keccak256(answer, salt, participant, bountyId)
  | 3. encrypt answer client-side for Ritual TEE key/session
  v
Encrypted payload storage
(IPFS / Arweave / Ritual Secret Storage / blob store)
  |
  | encryptedSubmissionReference + submissionHash
  v
AdvancedJudgingCoordinator
  |
  | submitEncryptedReference(...)
  v
EncryptedSubmissionRegistry
(stores metadata only, no plaintext)
  |
  | after deadline: computeEncryptedBundleHash(bountyId)
  v
IRitualJudgeAdapter
  |
  | requestBatchJudging(bountyId, bundleHash, submissionCount)
  v
Ritual TEE executor
  |
  | fetch ciphertexts, verify hashes, decrypt privately
  | build ONE prompt containing all answers + rubric
  v
Batch LLM
  |
  | ranking + winnerIndex + summary
  v
MockRitualTEE / production adapter
  |
  | receiveRitualJudgingResult(
  |   revealedBundleHash/ref,
  |   rankingHash/ref,
  |   summaryHash/ref,
  |   winnerIndex
  | )
  v
AdvancedJudgingCoordinator
  |
  | owner reviews proof/result and calls finalizeWinner()
  v
Winner receives reward
```

## Storage Model

### On-chain

Only the following data is stored on-chain for the Advanced Track:

| Required field | Implemented as |
|---|---|
| `bountyId` | `AdvancedBounty` key and `EncryptedSubmission.bountyId` |
| `participant` | `EncryptedSubmission.participant` |
| `commitment` | `EncryptedSubmission.commitment` |
| `encryptedSubmissionReference` | URI/reference string in registry |
| `submissionHash` | hash of ciphertext bytes |
| `submissionStatus` | `Submitted`, `JudgingRequested`, `Judged` |
| `winner` | `AdvancedBounty.winner` |
| `revealedBundleHash` | hash of final reveal bundle |
| `revealedBundleReference` | URI/reference to final reveal bundle |
| ranking | `rankingHash` + `rankingReference` only |
| summary | `summaryHash` + `summaryReference` only |

Plaintext answers and salts are never stored by the Advanced Track contracts.

### Off-chain

Off-chain storage contains:

- encrypted answer payloads;
- encrypted payload manifests used to derive the bundle hash;
- optional TEE attestation documents;
- final revealed answer bundle, if disclosure is part of bounty policy;
- ranking JSON and human-readable summary.

The contract stores references and hashes so a human/auditor can verify that the off-chain artifacts match the on-chain commitments.

## Plaintext Lifecycle

| Stage | Plaintext exists? | Who can access it? |
|---|---:|---|
| Participant writes answer | Yes | Participant/client only |
| Client encrypts answer | Yes, briefly | Participant/client only |
| Encrypted submission on IPFS/storage | No | Nobody should see plaintext; only ciphertext is stored |
| Contract submission | No | Contract receives only reference/hash/commitment |
| Ritual TEE batch judging | Yes, temporarily | TEE memory during the job |
| LLM prompt inside TEE workflow | Yes, as private batch input | TEE-controlled execution path and model call boundary |
| After result | Should be destroyed | TEE runtime should clear temporary plaintext buffers after job completion |
| Final reveal bundle | Optional | Public only if bounty policy chooses post-judging disclosure |

## How Encrypted Data Travels

1. The participant computes the same replay-safe commitment pattern used in Required Track:

   ```solidity
   keccak256(abi.encodePacked(answer, salt, participant, bountyId))
   ```

2. The participant encrypts `answer` client-side for the Ritual TEE public key/session key.
3. The ciphertext is uploaded to IPFS, Arweave, Ritual Secret Storage, or another content-addressed store.
4. The participant calls:

   ```solidity
   submitEncryptedReference(bountyId, commitment, encryptedSubmissionReference, submissionHash)
   ```

5. After the deadline, the owner calls `requestBatchJudging()` with the registry-computed `encryptedBundleHash`.
6. The adapter requests one Ritual TEE job for the full encrypted bundle.
7. The TEE fetches all ciphertexts, verifies each `submissionHash`, decrypts privately, and constructs one LLM prompt containing every valid submission.
8. The adapter returns only references/hashes for the result artifacts plus `winnerIndex`.

## Batch Judging Requirement

The Advanced Track does **not** judge one answer at a time.

Wrong:

```text
LLM(answer1)
LLM(answer2)
LLM(answer3)
```

Correct:

```text
BatchJudge([
  answer1,
  answer2,
  answer3
])
```

`MockRitualTEE` and the tests verify that the adapter receives one `submissionCount` for the complete bundle. In production, the Ritual TEE adapter should use this bundle to construct one prompt with all decrypted answers and the rubric.

## Final Reveal Bundle

`AdvancedJudgingCoordinator.receiveRitualJudgingResult()` supports:

- `revealedBundleHash`
- `revealedBundleReference`
- `rankingHash`
- `rankingReference`
- `summaryHash`
- `summaryReference`
- `winnerIndex`

The bundle/ranking/summary bodies remain off-chain. The contract stores only their hashes and references.

## Human In The Loop

The adapter can recommend a winner, but it cannot transfer reward automatically. The owner must explicitly call:

```solidity
finalizeWinner(bountyId)
```

This keeps subjective final payout under human control while the contract enforces objective conditions: authorized adapter, valid bundle/result hashes, valid winner index, and one-time payout.

## Mock / Local Fallback

Real Ritual TEE infrastructure may not be available in a local homework environment. The repository therefore includes `MockRitualTEE.sol`:

- implements `IRitualJudgeAdapter`;
- receives one batch judging request;
- records `bountyId`, `encryptedBundleHash`, and `submissionCount`;
- returns a deterministic `jobId`;
- lets tests simulate the TEE callback with hashes/references only;
- never receives or stores plaintext answers.

This is intentionally a mock adapter, not a claim that a live Ritual TEE job was executed.

## Remaining Production Integration Work

A real Ritual integration should replace or extend `MockRitualTEE` with an adapter that verifies:

- TEE executor identity;
- TEE attestation quote/proof;
- encryption key/session binding;
- ciphertext availability and hash match;
- exact ordered bundle hash;
- result hash matches the produced result JSON;
- job freshness and replay protection.
