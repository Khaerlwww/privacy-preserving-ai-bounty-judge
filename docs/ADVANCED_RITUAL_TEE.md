# Advanced Track: Ritual TEE Hidden Submissions

This document extends the required commit-reveal bounty judge with a Ritual-native hidden-submission architecture. The goal is stricter privacy: participant answers remain encrypted from submission through batch AI judging, and plaintext appears only on the participant device and temporarily inside a TEE-backed Ritual execution environment.

## Goals

- Participants encrypt answers client-side before publishing any metadata.
- The smart contract never receives plaintext answers.
- On-chain state stores only metadata, participant address, commitment hash, ciphertext reference/hash, judging status, and final winner/result commitments.
- Ritual TEE decrypts all eligible encrypted submissions privately.
- LLM judging happens in one batch prompt, not one model call per answer.
- The final winner can be finalized only after an adapter-submitted, hash-committed judging result.

## Architecture Diagram

```text
┌────────────────────┐
│ Participant Wallet │
│ + Local Browser    │
└─────────┬──────────┘
          │ 1. answer + salt generated locally
          │ 2. answer encrypted for Ritual TEE public key / session key
          ▼
┌────────────────────────────┐
│ Off-chain encrypted store  │
│ IPFS / Arweave / blob store│
│ ciphertext only            │
└─────────┬──────────────────┘
          │ encryptedAnswerURI + encryptedAnswerHash
          ▼
┌────────────────────────────┐
│ EncryptedAIJudge contract  │
│ - bountyId                 │
│ - participant              │
│ - commitment hash          │
│ - encrypted URI/hash       │
│ - judging/final status     │
│ - winner/result hash       │
└─────────┬──────────────────┘
          │ after submission deadline: requestRitualJudging(bundleHash)
          ▼
┌────────────────────────────┐
│ IRitualJudgeAdapter        │
│ production: Ritual TEE/oracle bridge
│ local tests: mock adapter  │
└─────────┬──────────────────┘
          │ one encrypted bundle request
          ▼
┌────────────────────────────┐
│ Ritual TEE Executor        │
│ - verifies bundle hash     │
│ - fetches ciphertexts      │
│ - decrypts inside TEE only │
│ - builds one batch prompt  │
└─────────┬──────────────────┘
          │ one LLM request with all answers + rubric
          ▼
┌────────────────────────────┐
│ LLM Batch Judging          │
│ ranking + scores + reasons │
└─────────┬──────────────────┘
          │ resultURI + resultHash + winnerIndex
          ▼
┌────────────────────────────┐
│ EncryptedAIJudge callback  │
│ submitJudgingResult()      │
│ finalizeWinner() pays once │
└────────────────────────────┘
```

## Plaintext Location

Plaintext answers exist only in these places:

1. **Participant device before encryption** — the browser/client prepares `answer`, `salt`, and ciphertext locally.
2. **Ritual TEE memory during judging** — the TEE decrypts all ciphertexts, constructs one LLM prompt, receives the ranking, then discards plaintext.
3. **Optional post-judging disclosure** — if the bounty policy chooses public auditability, the TEE can publish a revealed bundle after judging. This is optional and should be hash-committed.

Plaintext is never stored in `EncryptedAIJudge`, never emitted in events, and never required for finalization.

## What Is Stored On-Chain

`EncryptedAIJudge` stores:

| Field | Purpose |
|---|---|
| `bountyId` | Bounty identity and replay domain |
| `owner`, `title`, `rubric`, `reward`, `submissionDeadline` | Bounty metadata and economics |
| `participant` | Account that submitted the encrypted answer |
| `commitment` | Hash commitment to the private answer/salt/user/bounty context |
| `encryptedAnswerURI` | Pointer to ciphertext, e.g. `ipfs://...` |
| `encryptedAnswerHash` | Integrity commitment to ciphertext bytes |
| `encryptedBundleHash` | Hash of the ordered encrypted batch sent to Ritual TEE |
| `ritualJobId` | Adapter/Ritual correlation id |
| `resultHash`, `resultURI` | Integrity commitment and reference for final ranking/result |
| `winnerIndex`, `judgingComplete`, `finalized` | Finalization status |

No plaintext answer, salt, or decrypted prompt is stored on-chain.

## What Is Stored Off-Chain

Off-chain storage contains ciphertext and result artifacts:

- encrypted answer blobs, each encrypted client-side for the Ritual TEE key flow;
- optional encrypted metadata such as client nonce, ephemeral public key, encryption algorithm, and content type;
- an ordered encrypted bundle manifest used to compute `encryptedBundleHash`;
- final result JSON stored at `resultURI`, hash-committed by `resultHash`.

Example result JSON:

```json
{
  "bountyId": 1,
  "bundleHash": "0x...",
  "winnerIndex": 1,
  "ranking": [
    { "index": 1, "score": 94, "reason": "Best satisfies the rubric" },
    { "index": 0, "score": 88, "reason": "Strong but less complete" }
  ],
  "model": "ritual-tee-batch-judge/mock-or-production",
  "attestation": "tee-attestation-or-reference"
}
```

## Ritual TEE Submission Flow

1. Client computes a commitment:

   ```solidity
   keccak256(abi.encodePacked(answer, salt, msg.sender, bountyId))
   ```

2. Client encrypts `answer` locally for a Ritual TEE public key/session key.
3. Client uploads ciphertext to IPFS/Arweave/blob storage.
4. Client calls:

   ```solidity
   submitEncryptedAnswer(bountyId, commitment, encryptedAnswerURI, encryptedAnswerHash)
   ```

5. After the submission deadline, the owner constructs an ordered bundle of all encrypted submissions and calls:

   ```solidity
   requestRitualJudging(bountyId, encryptedBundleHash)
   ```

6. `IRitualJudgeAdapter` requests one TEE job.
7. TEE fetches all ciphertexts, verifies hashes and bundle order, decrypts inside the TEE, builds one prompt containing every answer and the rubric, calls the LLM once, and produces a ranked result.
8. Adapter calls:

   ```solidity
   submitJudgingResult(bountyId, resultHash, resultURI, winnerIndex)
   ```

9. Owner reviews the result/attestation and calls:

   ```solidity
   finalizeWinner(bountyId)
   ```

## Why Encrypted Submissions Improve Over Commit-Reveal

Required-track commit-reveal hides answers during the submission phase, but answers become public during reveal before AI judging/finalization. Encrypted submissions keep answers hidden through the judging step, which reduces idea-copying, intimidation, plagiarism, and strategy leakage. This also removes the requirement that participants reveal plaintext to the public just to become eligible. The tradeoff is added trust in encryption, TEE execution, adapter integrity, and off-chain availability.

## Why Batch Judging Is Fairer and Cheaper

Batch judging sends all eligible submissions to one LLM prompt under the same rubric and model context. This makes comparisons more consistent than judging answers one by one with different prompt histories or stochastic responses. It is also more cost-efficient because the protocol pays for one structured judging request rather than one request per submission. Batch output can include a full ranking, tie notes, and winner justification, making human review easier.

## Human Verification Before Finalizing

Before calling `finalizeWinner()`, the bounty owner should verify:

- the `encryptedBundleHash` matches the ordered submission manifest;
- each ciphertext hash in the manifest matches the on-chain `encryptedAnswerHash`;
- the TEE/result attestation or adapter proof is valid for the expected executor;
- `resultHash` matches the result JSON at `resultURI`;
- the winner index points to the intended participant;
- model reasoning follows the bounty rubric and did not ignore constraints.

The contract enforces objective state transitions and one-time payout. The human still checks subjective quality and whether the AI result is sensible.

## Trust Assumptions

- **TEE integrity:** The TEE runtime must correctly isolate plaintext from operators and external observers.
- **Key management:** The encryption key/session flow must ensure only the intended TEE job can decrypt submissions.
- **Adapter authorization:** Only the configured `IRitualJudgeAdapter` can submit results to the contract.
- **Off-chain availability:** Encrypted payloads and result documents must remain retrievable long enough for judging/audit.
- **LLM integrity:** The LLM can be biased, hallucinate, or fail to follow the rubric; human review remains necessary.
- **Bundle correctness:** The bundle hash must represent the exact ordered set of submissions the TEE judged.

## Limitations

- The current repository includes a clean Solidity interface and mock adapter, not a live Ritual SDK/precompile integration.
- The contract cannot prove by itself that a TEE truly decrypted the ciphertexts unless the production adapter verifies attestation/proofs.
- Ciphertext URI availability is an off-chain dependency.
- Winner correctness is only as strong as the adapter/result proof and human review.
- On-chain storage of URIs is convenient for homework/demo purposes but could be optimized by storing only hashes/CIDs in production.

## Mock / Local Fallback Behavior

When real Ritual TEE integration is unavailable, tests use `MockRitualJudgeAdapter`:

- `requestBatchJudging()` deterministically returns a `jobId` derived from contract, bounty id, bundle hash, and submission count.
- tests simulate the TEE callback by calling adapter `submitResult()`.
- mock result submission still respects the on-chain authorization boundary because only the adapter contract can call `submitJudgingResult()`.
- no plaintext answer is passed to `EncryptedAIJudge` in the mock flow.

This keeps the contract boundary realistic while avoiding fake claims that a live Ritual TEE job ran.

## Test Plan

Implemented/mock-tested:

- encrypted submission accepted;
- plaintext never stored on-chain;
- invalid encrypted payload rejected;
- duplicate participant/ciphertext rejected;
- judging cannot happen before deadline;
- judging result cannot be submitted by unauthorized caller;
- one batch judging request goes through the mock adapter;
- winner cannot be finalized before judging;
- winner finalization succeeds after valid adapter result;
- invalid winner index rejected during adapter callback;
- existing required-track commit-reveal tests still pass.

Production Ritual integration tests should add:

- TEE public key discovery and client-side encryption fixture;
- ciphertext retrieval from the chosen storage layer;
- TEE attestation/proof verification in the adapter;
- result hash verification against the produced result JSON;
- failure cases for missing ciphertext, malformed result, wrong executor, and stale job id.

## Advanced Track Reflection

In a bounty system, public data should include the rules, reward, deadlines, participant commitments, encrypted payload commitments, final result hash, and winner so the process can be audited. The actual answers, salts, decrypted prompt, and model-private reasoning context should stay hidden until judging is complete, because early visibility lets competitors copy or strategically improve submissions. AI should compare all eligible submissions in one batch and produce a ranked recommendation using the published rubric. The human bounty owner should still verify the TEE/result proof, review the AI reasoning, and finalize payout because model output can be wrong or biased. The smart contract should enforce objective rules such as deadlines, eligibility, adapter authorization, result commitment, and one-time payout. The TEE should provide temporary confidential execution, but it should not replace public commitments and human accountability. This split keeps the system auditable without exposing participant work before it is judged.
