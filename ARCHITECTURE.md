# Architecture Note: Privacy-Preserving AI Bounty Judge

## Required Track: Commit-Reveal Flow

```text
Submission
↓
Commitment Storage
↓
Reveal
↓
Verification
↓
Valid Answers
↓
Batch AI Judging
↓
Winner Finalization
```

### 1. Submission

During the submission phase, participants do not publish their plaintext answers. They locally compute:

```solidity
keccak256(abi.encodePacked(answer, salt, msg.sender, bountyId))
```

Then they call:

```solidity
submitCommitment(bountyId, commitment)
```

Only the `bytes32` commitment is stored on-chain.

### 2. Commitment Storage

The contract stores:

- participant address
- commitment hash
- revealed flag
- empty answer placeholder

Each participant can commit only once per bounty. The contract also rejects exact duplicate commitments for the same bounty.

### 3. Reveal

After the submission deadline and before the reveal deadline, participants call:

```solidity
revealAnswer(bountyId, answer, salt)
```

This is the first time the plaintext answer appears on-chain in the required track.

### 4. Verification

The contract recomputes the commitment using the revealed `answer`, `salt`, `msg.sender`, and `bountyId`. If it does not match the stored commitment, the reveal reverts. This prevents invalid reveals, copied commitments from other wallets, and replaying commitments across bounties.

### 5. Valid Answers

Only submissions with `revealed == true` are eligible for judging. Unrevealed commitments remain visible as commitments, but they cannot win and cannot be used by `finalizeWinner()`.

### 6. Batch AI Judging

After the reveal deadline, the owner calls:

```solidity
judgeAll(bountyId, llmInput)
```

The `llmInput` should be built from all valid revealed answers together. This avoids one LLM call per answer and lets the AI compare submissions side-by-side against the same rubric. The contract stores the returned/review bytes as `aiReview`.

### 7. Winner Finalization

After judging is complete, the owner calls:

```solidity
finalizeWinner(bountyId, winnerIndex)
```

The contract validates that `winnerIndex` exists and points to a revealed submission. It then finalizes the bounty, zeroes the reward, and pays the winner once.

## Why Commit-Reveal Prevents Idea Copying

The old workshop flow made every answer public immediately, so later participants could read earlier answers and submit improved versions. Commit-reveal separates proof of submission from the answer itself. During the submission phase, competitors can see that a participant committed, but they cannot learn the answer or salt from the hash. Because the hash includes `msg.sender` and `bountyId`, another participant cannot copy the commitment and reveal it as their own. After the submission deadline, no new commitments are accepted, so revealed answers cannot be copied into fresh submissions.

## Advanced Track: Ritual-Native Hidden Submissions

A stronger Ritual-native design can keep plaintext answers hidden until the AI judging step completes.

```text
Participant
  ↓ encrypt answer for Ritual TEE / key flow
Off-chain encrypted storage
  ↓ encryptedAnswerRef + ciphertextHash
Smart contract
  ↓ judgeAll()
Ritual TEE executor
  ↓ decrypt all answers privately
Batch LLM judging
  ↓ winnerIndex + ranking + revealed bundle hash
Smart contract finalization
```

### Plaintext Location

Plaintext answers should exist only:

1. on the participant's local machine before encryption;
2. inside the Ritual TEE during private judging;
3. in the final revealed bundle if the protocol chooses to publish all answers after judging.

Plaintext should not be stored on-chain during the submission phase.

### On-Chain Storage

The contract stores:

- bounty metadata and deadlines;
- participant address;
- encrypted answer reference, such as `ipfs://...` or `storage-ref://...`;
- ciphertext hash;
- final winner index;
- final revealed bundle reference and hash.

Large plaintext answers should not be stored in contract storage because it is expensive and public.

### Off-Chain Storage

Off-chain storage contains encrypted answer blobs or encrypted answer bundles. The storage layer can be IPFS, Arweave, object storage, or a Ritual-compatible private storage flow. The contract commits to the off-chain data through hashes.

### Batch LLM Judging

The Ritual TEE receives all encrypted references in one judging request. It decrypts all submissions privately, builds one prompt containing every valid answer and the rubric, and sends that single batch to the LLM. The LLM returns a ranking, scores, reasons, and a recommended winner.

### Final Reveal

After judging, the system can publish either:

- all plaintext answers in a revealed bundle; or
- a reference to the revealed bundle plus `revealedAnswersHash`.

The contract verifies the final bundle by storing the hash. This gives public auditability without exposing answers before judging.

## Reflection

In a bounty system, the bounty rules, deadlines, reward amount, commitments, and final winner should be public so everyone can verify that the process is fair. The actual answers and salts should stay hidden during the submission phase because public answers allow later participants to copy or improve earlier work. In the commit-reveal design, participants first publish only a hash commitment, then reveal the answer and salt after the submission deadline. In a Ritual-native private design, plaintext answers should exist only on the participant’s device and inside the Ritual TEE during judging, while the chain stores ciphertext references and hashes. AI should evaluate all eligible submissions together and recommend a ranking or winner based on the bounty rubric. A human bounty owner should still finalize the payout because AI output can be wrong, biased, or malformed. The smart contract should enforce objective rules such as deadlines, valid reveals, eligibility, and one-time reward payment.
