# Privacy-Preserving AI Bounty Judge

A Ritual Chain workshop homework implementation with two compatible tracks:

1. **Required Track:** commit-reveal bounty judging on any EVM chain.
2. **Advanced Track:** Ritual-native hidden submissions using encrypted references, a modular TEE adapter boundary, one batch LLM judging flow, and human owner finalization.

The project is intentionally **not rewritten from scratch**. The existing Required Track remains in `AIJudge.sol`, while the Advanced Track is additive and modular.

## Repository Audit Summary

### Contracts

| File | Purpose | Status |
|---|---|---|
| `hardhat/contracts/AIJudge.sol` | Required Track commit-reveal flow | Preserved |
| `hardhat/contracts/interfaces/IRitualJudgeAdapter.sol` | Adapter interface for Ritual TEE / mock execution | Added |
| `hardhat/contracts/EncryptedSubmissionRegistry.sol` | Stores encrypted submission references/hashes/status only | Added |
| `hardhat/contracts/AdvancedJudgingCoordinator.sol` | Advanced bounty lifecycle, bundle verification, result callback, finalization | Added |
| `hardhat/contracts/MockRitualTEE.sol` | Local mock adapter for TEE batch judging result callbacks | Added |
| `hardhat/contracts/utils/PrecompileConsumer.sol` | Workshop utility contract | Existing |

### Tests

| File | Coverage |
|---|---|
| `hardhat/test/AIJudgeCommitReveal.t.sol` | Required Track commit/reveal/judge/finalize security tests |
| `hardhat/test/AdvancedJudgingCoordinator.t.sol` | Modular Advanced Track registry/coordinator/mock TEE tests plus Required Track compatibility |

### Documentation

| File | Purpose |
|---|---|
| `README.md` | Main lifecycle, commands, security, limitations |
| `ARCHITECTURE.md` | Required + Advanced architecture note and reflection |
| `docs/Advanced_Ritual_TEE.md` | Ritual TEE hidden submission architecture |
| `docs/Architecture.md` | Modular contract architecture |
| `docs/SequenceDiagram.md` | Required and Advanced sequence diagrams |
| `docs/ThreatModel.md` | Threat model and mitigations |

### Missing Advanced Track Features Found During Audit

The repo already had Required Track commit-reveal. Missing pieces were the exact modular Advanced Track components requested by the spec:

- `MockRitualTEE.sol`
- `EncryptedSubmissionRegistry.sol`
- `AdvancedJudgingCoordinator.sol`
- richer final reveal bundle support: `revealedBundleHash/ref`, `rankingHash/ref`, `summaryHash/ref`
- explicit bundle hash verification before TEE request
- dedicated threat model and sequence diagram docs
- tests proving modular adapter/coordinator/registry compatibility

Those are now implemented.

## Required Track Lifecycle

File: `hardhat/contracts/AIJudge.sol`

```text
Owner creates bounty
↓
submitCommitment(bountyId, commitment)
↓
commitments stored
↓
submission closes
↓
revealAnswer(bountyId, answer, salt)
↓
commit verified
↓
judgeAll(bountyId, llmInput)
↓
finalizeWinner(bountyId, winnerIndex)
```

Participants generate commitments off-chain:

```solidity
bytes32 commitment = keccak256(
    abi.encodePacked(answer, salt, msg.sender, bountyId)
);
```

Including `msg.sender` prevents commitment theft/front-running. Including `bountyId` prevents replay across bounties. Only valid revealed submissions can win.

## Advanced Track Lifecycle

Files:

- `AdvancedJudgingCoordinator.sol`
- `EncryptedSubmissionRegistry.sol`
- `IRitualJudgeAdapter.sol`
- `MockRitualTEE.sol`

```text
Participant
↓
Encrypt answer client-side
↓
Encrypted payload
↓
IPFS / Ritual Secret Storage
↓
submit encrypted reference
↓
Smart contract stores metadata only
↓
Ritual TEE decrypts privately
↓
Batch LLM judges all submissions together
↓
Ranking + winner recommendation
↓
Owner finalizes explicitly
```

The Advanced Track contract storage includes only:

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

It never stores plaintext answers, decrypted prompts, salts, or complete answer bundles.

## Ritual TEE Explanation

Plaintext exists only:

1. on the participant device before encryption;
2. temporarily inside Ritual TEE memory during private batch judging;
3. optionally inside a post-judging reveal bundle if the bounty policy requires disclosure.

Encrypted data travels as ciphertext through IPFS, Ritual Secret Storage, Arweave, or blob storage. The chain stores references and hashes. The TEE fetches ciphertexts, verifies `submissionHash` values, decrypts privately, builds one prompt containing all submissions and the rubric, sends that single batch to the LLM, and returns hash/reference-only results to the adapter callback.

## Batch Judging

The homework requires batch judging, not one LLM call per answer.

Wrong:

```text
LLM(answer1)
LLM(answer2)
LLM(answer3)
```

Correct:

```text
BatchJudge([answer1, answer2, answer3])
```

`AdvancedJudgingCoordinator.requestBatchJudging()` verifies the registry-computed bundle hash and sends one request to `IRitualJudgeAdapter` with the total `submissionCount`.

## Human In The Loop

AI recommends. The owner finalizes.

The adapter can call `receiveRitualJudgingResult()` with hashes/references and a `winnerIndex`, but it cannot pay the winner automatically. The owner must explicitly call:

```solidity
finalizeWinner(bountyId)
```

This preserves human judgment for subjective bounty decisions.

## Security Considerations

| Threat | Mitigation |
|---|---|
| Duplicate commitment | participant index rejects multiple submissions |
| Duplicate reveal | `revealed` flag in Required Track |
| Early reveal | Required Track deadline gate |
| Late reveal | Required Track reveal deadline gate |
| Replay attack | commitments include `bountyId` |
| Commitment theft/front-running | commitments include participant address |
| Unauthorized judge | Required Track owner-only; Advanced Track adapter-only callback |
| Unauthorized finalize | owner-only `finalizeWinner()` |
| Invalid encrypted bundle | coordinator recomputes registry bundle hash |
| Invalid revealed hash/reference | callback rejects zero hashes/empty references |
| Auto transfer from AI | impossible; owner must finalize |
| Double payout | `finalized` flag + reward zeroing before transfer |

See `docs/ThreatModel.md` for the full threat model.

## Gas Considerations

- Required Track stores plaintext answers after reveal, which is simple but storage-expensive.
- Advanced Track stores only references and hashes, reducing on-chain plaintext/storage footprint.
- String references are kept for homework readability; production can store fixed-size CIDs/hashes for lower gas.
- Bundle verification loops over submissions, so `MAX_SUBMISSIONS_PER_BOUNTY` is capped at 50 in the registry.
- Payout uses Checks-Effects-Interactions.

## Testing

Run all Solidity tests:

```bash
cd hardhat
forge test -vvv
```

Run Hardhat compile and Solidity tests through Hardhat:

```bash
cd hardhat
npx hardhat compile
npx hardhat test
```

Run frontend build:

```bash
cd web
npm install
npm run build
```

Implemented tests cover:

- Required Track commitment success;
- duplicate commitment rejection;
- reveal success;
- invalid salt/answer rejection;
- early/late/double reveal rejection;
- unauthorized judging/finalization rejection;
- successful batch judging and finalization;
- encrypted reference submission;
- plaintext-not-stored invariant;
- invalid encrypted payload rejection;
- bundle hash verification;
- unauthorized adapter result rejection;
- owner finalization after mock TEE result;
- batch judging with all submissions together;
- mock Ritual adapter behavior;
- commit-reveal compatibility after adding Advanced Track.

## Known Limitations

- Required Track plaintext becomes public during reveal by design.
- `MockRitualTEE` is a local mock and does not provide real TEE confidentiality.
- Real Ritual TEE attestation verification is documented but not executed locally.
- Off-chain ciphertext availability depends on the chosen storage layer.
- Contracts cannot judge LLM reasoning quality; the owner must review before finalization.
- A malicious or negligent owner can choose not to finalize even after a valid recommendation.

## Future Work For Real Ritual Integration

- Replace `MockRitualTEE` with a production Ritual adapter.
- Verify TEE attestation/executor identity on callback.
- Bind encryption keys/session keys to the exact TEE job.
- Add client-side encryption UI helpers.
- Store compact CIDs/hashes instead of full string references.
- Add off-chain verifier script for bundle hash, result hash, ranking hash, and summary hash.

## Reflection

In a bounty system, rules, deadlines, reward amounts, commitments, encrypted references, hashes, and final winner selection should be public so the process remains auditable. Participant answers, salts, decrypted prompts, and private model inputs should stay hidden until the appropriate judging or disclosure phase because early visibility invites copying and strategic plagiarism. AI should evaluate all eligible answers together in one batch and recommend a ranking based on the published rubric. The human bounty owner should verify the AI reasoning, TEE evidence, bundle hashes, and final recommendation before paying anyone. Smart contracts should enforce objective rules such as deadlines, eligibility, adapter authorization, valid indexes, and one-time payout. TEE execution improves confidentiality, but it still relies on correct key management, attestation, and off-chain data availability. The best design combines public auditability, private submissions, AI assistance, and explicit human accountability.
