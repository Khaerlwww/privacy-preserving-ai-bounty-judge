# Sequence Diagram

## Required Track Sequence

```text
Owner
  |
  | createBounty(title, rubric, submissionDeadline, revealDeadline) + reward
  v
AIJudge
  |
Participant
  |
  | compute commitment = keccak256(answer, salt, participant, bountyId)
  | submitCommitment(bountyId, commitment)
  v
AIJudge stores commitment only
  |
  | after submissionDeadline
  v
Participant
  |
  | revealAnswer(bountyId, answer, salt)
  v
AIJudge verifies commitment
  |
  | after revealDeadline
  v
Owner / off-chain Ritual service
  |
  | build one llmInput from all valid revealed answers
  | judgeAll(bountyId, llmInput)
  v
AIJudge stores batch review bytes
  |
Owner
  |
  | finalizeWinner(bountyId, winnerIndex)
  v
Winner receives reward
```

## Advanced Track Sequence

```text
Participant Client
  |
  | answer + salt stay local
  | commitment = keccak256(answer, salt, participant, bountyId)
  | encrypt answer for Ritual TEE key/session
  v
Encrypted Payload
  |
  | upload ciphertext to IPFS / Ritual Secret Storage
  v
Off-chain Storage
  |
  | encryptedSubmissionReference + submissionHash
  v
AdvancedJudgingCoordinator
  |
  | submitEncryptedReference(bountyId, commitment, ref, hash)
  v
EncryptedSubmissionRegistry
  |
  | stores participant, commitment, ref, hash, status
  | plaintext not accepted
  v
Submission Deadline
  |
Owner
  |
  | bundleHash = registry.computeEncryptedBundleHash(bountyId)
  | requestBatchJudging(bountyId, bundleHash)
  v
AdvancedJudgingCoordinator
  |
  | verifies bundleHash
  | marks submissions JudgingRequested
  | calls adapter.requestBatchJudging(..., submissionCount)
  v
IRitualJudgeAdapter / MockRitualTEE
  |
  | one batch job for ALL submissions
  v
Ritual TEE Executor
  |
  | fetch ciphertexts
  | verify submissionHash values
  | decrypt all answers privately
  | build ONE prompt with all answers + rubric
  v
Batch LLM
  |
  | returns ranking + winnerIndex + summary
  v
Ritual TEE / Adapter
  |
  | produces revealedBundleHash/ref
  | produces rankingHash/ref
  | produces summaryHash/ref
  v
AdvancedJudgingCoordinator
  |
  | receiveRitualJudgingResult(...)
  | stores only hashes/references + winnerIndex
  v
Owner Human Review
  |
  | verify hashes, refs, attestation, and AI reasoning
  | finalizeWinner(bountyId)
  v
Winner receives reward
```

## Data Visibility Sequence

```text
Local answer          : participant device only
Ciphertext            : off-chain storage + public reference
Commitment/hash/ref   : public on-chain
Plaintext in TEE      : temporary private execution memory
LLM batch prompt      : built inside TEE workflow
Result bundle/ranking : off-chain artifact
Result hash/ref       : public on-chain
Winner/finalization   : public on-chain
```
