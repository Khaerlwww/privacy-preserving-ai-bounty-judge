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

The advanced track is implemented as an additive contract boundary that does **not** break the required commit-reveal flow:

- `hardhat/contracts/AdvancedJudgingCoordinator.sol` coordinates reward escrow, batch judging requests, adapter callbacks, and owner finalization.
- `hardhat/contracts/EncryptedSubmissionRegistry.sol` stores encrypted submission metadata only.
- `hardhat/contracts/interfaces/IRitualJudgeAdapter.sol` defines the adapter boundary for a production Ritual TEE bridge or a local mock.
- `hardhat/contracts/MockRitualTEE.sol` provides local mock fallback for the Ritual TEE adapter.
- `hardhat/test/AdvancedJudgingCoordinator.t.sol` proves the modular mock flow: encrypted submission, no plaintext storage, bundle-hash verification, adapter-only result submission, and winner finalization after a valid result.
- `docs/Advanced_Ritual_TEE.md` contains the full markdown diagram, plaintext lifecycle, on-chain/off-chain storage split, TEE batch judging flow, fallback behavior, test plan, trust assumptions, limitations, and advanced reflection.

Short flow:

```text
Client encrypts answer locally
↓
Off-chain encrypted blob storage
↓
EncryptedSubmissionRegistry stores commitment + URI/hash metadata only
↓
Owner requests one Ritual TEE batch judging job after deadline
↓
TEE decrypts all ciphertexts privately and builds one LLM prompt
↓
Adapter submits result hashes/references + winnerIndex
↓
Owner finalizes winner after reviewing the verifiable result
```

Plaintext answers are never sent to the advanced-track contract. They exist only on the participant device, temporarily inside the Ritual TEE during batch judging, and optionally in a post-judging disclosure bundle if the bounty policy requires public auditability.

## Reflection

In a bounty system, the bounty rules, deadlines, reward amount, commitments, and final winner should be public so everyone can verify that the process is fair. The actual answers and salts should stay hidden during the submission phase because public answers allow later participants to copy or improve earlier work. In the commit-reveal design, participants first publish only a hash commitment, then reveal the answer and salt after the submission deadline. In a Ritual-native private design, plaintext answers should exist only on the participant’s device and inside the Ritual TEE during judging, while the chain stores ciphertext references and hashes. AI should evaluate all eligible submissions together and recommend a ranking or winner based on the bounty rubric. A human bounty owner should still finalize the payout because AI output can be wrong, biased, or malformed. The smart contract should enforce objective rules such as deadlines, valid reveals, eligibility, and one-time reward payment.
