# Threat Model

## Scope

This threat model covers both homework tracks:

- Required Track: `AIJudge.sol` commit-reveal flow.
- Advanced Track: `AdvancedJudgingCoordinator.sol`, `EncryptedSubmissionRegistry.sol`, `IRitualJudgeAdapter.sol`, and `MockRitualTEE.sol`.

## Assets

| Asset | Protection goal |
|---|---|
| Participant answer | Hidden until reveal in Required Track; hidden through TEE judging in Advanced Track |
| Salt | Private until Required Track reveal; never needed on-chain in Advanced Track |
| Commitment | Binds participant, answer, salt, and bounty |
| Encrypted payload | Integrity and availability |
| Bundle hash | Exact ordered set of encrypted submissions judged by TEE |
| Result hashes | Integrity for reveal bundle, ranking, and summary |
| Reward escrow | Paid once to valid finalized winner |
| Owner finalization right | Only bounty owner can finalize |
| Adapter callback | Only configured Ritual adapter can submit Advanced Track results |

## Threats and Mitigations

| Threat | Mitigation |
|---|---|
| Duplicate commitment | Per-bounty participant index rejects a second submission from same participant. |
| Commitment theft / front-running | Commitment includes `msg.sender`/participant and `bountyId`, so copied commitments cannot be revealed as another wallet or replayed into another bounty. |
| Replay attack across bounties | Commitment includes `bountyId`. |
| Early reveal | Required Track `revealAnswer()` reverts before `submissionDeadline`. |
| Late reveal | Required Track `revealAnswer()` reverts at/after `revealDeadline`. |
| Duplicate reveal | Required Track stores `revealed` flag and rejects repeated reveal. |
| Public plaintext during submission | Required Track stores only commitment before reveal; Advanced Track never stores plaintext. |
| Invalid encrypted payload | Registry rejects empty reference, overlong reference, zero hash, duplicate ciphertext hash. |
| Invalid bundle hash | Coordinator recomputes bundle hash from registry and rejects mismatches. |
| Per-answer LLM bias/cost | Advanced coordinator requests one batch job with full `submissionCount`; docs require `BatchJudge([...])`. |
| Unauthorized judge | Required Track `judgeAll()` is owner-only; Advanced result callback is adapter-only. |
| Unauthorized finalize | `finalizeWinner()` is owner-only. |
| Auto payout from AI output | Advanced adapter only records recommendation; owner must explicitly finalize. |
| Invalid winner index | Required and Advanced Track verify index is within submitted set. |
| Double finalization | `finalized` flag and reward zeroing prevent repeated payout. |
| Reentrancy on payout | State is updated and reward zeroed before external transfer. |
| Invalid revealed hash/reference | Advanced callback rejects zero hashes, empty references, and overlong references. |
| TEE/operator plaintext access | Trust assumption: production Ritual TEE must isolate memory and verify attestation; mock does not claim real secrecy. |
| Off-chain data unavailable | Hash/reference model allows detection but not guaranteed availability; use durable storage in production. |

## Trust Assumptions

- Participants generate strong salts and keep them private.
- In Advanced Track, client encryption targets the correct Ritual TEE key/session.
- Production TEE adapter verifies executor identity and attestation before callback.
- Off-chain encrypted payloads and result artifacts remain available.
- The LLM can make mistakes; the human owner reviews output before finalization.
- The owner is trusted to finalize according to the bounty rules.

## Known Limitations

- Required Track plaintext becomes public during reveal by design.
- Advanced Track mock adapter does not provide real confidentiality or attestation.
- Contracts cannot inspect LLM reasoning quality.
- Contracts store string references for readability; production deployments may prefer fixed-size CIDs/hashes for lower gas.
- A malicious owner can choose not to finalize even after a valid AI recommendation.

## Human Verification Checklist

Before Advanced Track finalization, verify:

1. `encryptedBundleHash` equals the ordered registry bundle.
2. every `submissionHash` matches the ciphertext at its reference.
3. TEE attestation/proof references the expected executor and code path.
4. `revealedBundleHash`, `rankingHash`, and `summaryHash` match their off-chain artifacts.
5. `winnerIndex` resolves to the intended participant.
6. the ranking and summary follow the rubric and do not ignore important constraints.
