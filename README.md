# Privacy-Preserving AI Bounty Judge

A Ritual Chain workshop project that implements a privacy-preserving AI bounty judging workflow in two compatible tracks:

- **Required Track:** EVM-compatible commit-reveal bounty judging in `AIJudge.sol`.
- **Advanced Track:** Ritual-native hidden submissions with encrypted metadata, a TEE adapter boundary, batch judging, and human finalization.

The Advanced Track is additive. It does not replace or weaken the Required Track contract.

## Features

- Commit-reveal submissions using `keccak256(answer, salt, participant, bountyId)`.
- Deadline-gated submission, reveal, judging, and finalization phases.
- Batch AI judging through `judgeAll()` after all valid reveals are known.
- Owner-only winner finalization and one-time reward payout.
- Advanced encrypted-submission registry that stores metadata only.
- Mock Ritual TEE adapter for local testing of one batch judging request.
- Hash/reference-only Advanced Track result storage for reveal bundles, rankings, and summaries.
- Foundry + Hardhat test coverage for happy paths and security reverts.
- Next.js frontend for the Required Track workflow.

## Repository Structure

```text
README.md
ARCHITECTURE.md
LICENSE
docs/
  Advanced_Ritual_TEE.md
  Architecture.md
  SequenceDiagram.md
  ThreatModel.md
hardhat/
  contracts/
    AIJudge.sol
    AdvancedJudgingCoordinator.sol
    EncryptedSubmissionRegistry.sol
    MockRitualTEE.sol
    interfaces/IRitualJudgeAdapter.sol
  ignition/modules/AIJudge.ts
  test/
web/
  src/
```

## Required Track

Contract: `hardhat/contracts/AIJudge.sol`

```text
Owner creates bounty
  -> participants submit commitment hashes
  -> submission deadline passes
  -> participants reveal answer + salt
  -> owner calls judgeAll() with one batch review payload
  -> owner calls finalizeWinner()
  -> winner receives reward
```

Participants compute commitments off-chain:

```solidity
bytes32 commitment = keccak256(
    abi.encodePacked(answer, salt, participant, bountyId)
);
```

The participant address prevents copied commitments from being revealed by another wallet. The bounty id prevents replay across bounties. Before reveal, only hashes are stored on-chain.

## Advanced Track

Contracts:

- `AdvancedJudgingCoordinator.sol`
- `EncryptedSubmissionRegistry.sol`
- `IRitualJudgeAdapter.sol`
- `MockRitualTEE.sol`

```text
Participant encrypts answer locally
  -> uploads ciphertext off-chain
  -> submits commitment + encrypted reference + ciphertext hash
  -> registry stores metadata only
  -> owner requests one batch judging job
  -> Ritual TEE adapter judges all encrypted submissions together
  -> adapter returns result hashes/references + winner recommendation
  -> owner reviews and finalizes payout
```

Advanced Track on-chain state stores only metadata:

- participant address
- commitment
- encrypted submission reference
- ciphertext hash
- submission status
- encrypted bundle hash
- result artifact hashes/references
- winner index and winner address

Plaintext answers, salts, decrypted prompts, and complete answer bundles are not stored by the Advanced Track contracts.

## Architecture

High-level docs:

- [`ARCHITECTURE.md`](ARCHITECTURE.md) — Required + Advanced architecture note and reflection.
- [`docs/Architecture.md`](docs/Architecture.md) — contract responsibility overview.
- [`docs/Advanced_Ritual_TEE.md`](docs/Advanced_Ritual_TEE.md) — Advanced Track Ritual TEE design.
- [`docs/SequenceDiagram.md`](docs/SequenceDiagram.md) — Required and Advanced flow diagrams.
- [`docs/ThreatModel.md`](docs/ThreatModel.md) — threat model and mitigations.

## Getting Started

### Installation

```bash
cd hardhat
pnpm install

cd ../web
pnpm install
```

`npm install` also works if pnpm is not available.

### Compile

```bash
cd hardhat
npx hardhat compile
forge build
```

### Run Tests

```bash
cd hardhat
forge test -vvv
npx hardhat test
```

### Run Frontend

```bash
cd web
cp .env.example .env.local
pnpm dev
```

The frontend requires `NEXT_PUBLIC_CONTRACT_ADDRESS` once `AIJudge` is deployed.

### Build Frontend

```bash
cd web
pnpm build
pnpm lint
```

## Project Lifecycle

### Required Track lifecycle

1. Bounty owner creates a funded bounty.
2. Participants submit commitment hashes.
3. After the submission deadline, participants reveal answer + salt.
4. Contract verifies each reveal against the stored commitment.
5. Owner submits one batch AI review payload via `judgeAll()`.
6. Owner finalizes a valid revealed winner.
7. Contract pays the reward exactly once.

### Advanced Track lifecycle

1. Participant encrypts the answer locally.
2. Participant stores ciphertext off-chain and submits reference/hash metadata.
3. Registry computes an ordered encrypted bundle hash.
4. Coordinator requests one TEE batch judging job through `IRitualJudgeAdapter`.
5. Adapter returns result artifact hashes/references and a winner recommendation.
6. Owner reviews the result and explicitly finalizes payout.

## Security Design

| Risk | Mitigation |
|---|---|
| Commitment theft | Commitment includes participant address. |
| Cross-bounty replay | Commitment includes bounty id. |
| Duplicate submission | Per-bounty participant index and commitment tracking. |
| Early/late reveal | Deadline checks around `revealAnswer()`. |
| Invalid reveal | Commitment recomputation must match. |
| Unrevealed winner | `finalizeWinner()` requires the selected submission to be revealed. |
| Unauthorized judging/finalization | Owner-only Required Track calls; adapter-only Advanced callback. |
| Double payout | Finalized flag and reward zeroing before external transfer. |
| Advanced plaintext leakage | Registry/coordinator accept only encrypted references and hashes. |

See [`docs/ThreatModel.md`](docs/ThreatModel.md) for the detailed threat model.

## Advanced Ritual TEE Design

The production Advanced Track adapter should verify:

- executor identity and attestation;
- encryption key/session binding;
- ciphertext availability and hash integrity;
- ordered bundle hash correctness;
- result artifact hashes;
- callback freshness and replay protection.

`MockRitualTEE.sol` is a local fallback used for deterministic tests. It proves the adapter boundary and batch workflow, but it does not provide real TEE confidentiality.

## Reflection

A fair bounty system should make rules, deadlines, rewards, commitments, final winner, and payout public. Answers and salts should stay hidden while submissions are open so later participants cannot copy or improve earlier answers. In the Required Track, answers become public during reveal because the assignment requires on-chain commit-reveal. In the Advanced Track, plaintext should remain off-chain and appear only on the participant device and temporarily inside a Ritual TEE during batch judging.

AI should recommend a winner by comparing all eligible submissions against the same rubric in one batch. A human owner should still finalize the payout because subjective judging can be wrong, biased, malformed, or require context outside the model output.

## Known Limitations

- Required Track plaintext becomes public during reveal by design.
- `MockRitualTEE` is a local mock, not a live Ritual TEE integration.
- Real TEE attestation verification is documented but not implemented locally.
- Off-chain ciphertext/result availability depends on the chosen storage layer.
- The frontend currently focuses on the Required Track workflow.
- Contracts enforce objective rules but cannot verify subjective LLM quality.

## Future Improvements

- Replace `MockRitualTEE` with a production Ritual adapter.
- Add client-side encryption and encrypted upload support to the frontend.
- Store fixed-size content identifiers instead of string references for lower gas.
- Add deployment modules for the Advanced Track contracts.
- Add optional off-chain indexer support for bounty discovery.

## License

MIT — see [`LICENSE`](LICENSE).
