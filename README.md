# Privacy-Preserving AI Bounty Judge

This repository extends the Ritual Chain workshop bounty judge into a secure commit-reveal bounty system. The original workshop flow stored plaintext submissions immediately, which allowed later participants to copy earlier ideas. The updated contract hides answers during the submission phase by accepting only commitment hashes, then verifies revealed answers after the submission deadline.

## Project Overview

- `hardhat/contracts/AIJudge.sol` — production-quality commit-reveal bounty contract.
- `hardhat/test/AIJudgeCommitReveal.t.sol` — Foundry tests for valid and invalid commit/reveal flows.
- `web/` — workshop frontend updated to create commit/reveal bounties, submit commitments, reveal answers, and batch revealed submissions for AI judging.
- `ARCHITECTURE.md` — architecture note and reflection response.

## Bounty Lifecycle

1. **Create bounty** — the owner creates a bounty with a reward, rubric, submission deadline, and reveal deadline.
2. **Submit commitment** — participants locally compute a commitment hash and submit only that hash on-chain.
3. **Reveal answer** — after the submission deadline, participants reveal their exact answer and salt.
4. **Verify reveal** — the contract recomputes the commitment and accepts only matching reveals.
5. **Batch AI judging** — after the reveal deadline, the owner calls `judgeAll()` with one batch AI review payload built only from valid revealed answers.
6. **Finalize winner** — after judging, the owner finalizes one revealed submission as the winner and the contract pays the reward once.

## Contract Architecture

The `AIJudge` contract tracks each bounty and submission with:

```solidity
struct Submission {
    address submitter;
    bytes32 commitment;
    bool revealed;
    string answer;
}

struct Bounty {
    address owner;
    string title;
    string rubric;
    uint256 reward;
    uint256 submissionDeadline;
    uint256 revealDeadline;
    bool judgingStarted;
    bool judged;
    bool finalized;
    bytes aiReview;
    uint256 winnerIndex;
    uint256 revealedCount;
    Submission[] submissions;
}
```

Additional mappings enforce one commitment per participant and prevent exact duplicate commitment reuse per bounty.

## Commit Generation

Participants generate the commitment off-chain:

```solidity
bytes32 commitment = keccak256(
    abi.encodePacked(answer, salt, msg.sender, bountyId)
);
```

Including `msg.sender` prevents another wallet from front-running or reusing a copied commitment. Including `bountyId` prevents replaying the same commitment across different bounties. The salt should be a private `bytes32` value kept secret until reveal.

## Reveal Verification

During the reveal phase, the participant calls:

```solidity
revealAnswer(uint256 bountyId, string calldata answer, bytes32 salt)
```

The contract recomputes:

```solidity
keccak256(abi.encodePacked(answer, salt, msg.sender, bountyId))
```

If the recomputed hash does not match the stored commitment, the reveal reverts. A participant cannot reveal twice, reveal before the submission deadline, or reveal after the reveal deadline.

## AI Judging Workflow

`judgeAll(uint256 bountyId, bytes calldata llmInput)` is callable only by the bounty owner after the reveal phase is complete. The frontend/off-chain Ritual workflow prepares `llmInput` from valid revealed submissions only, so all submissions are judged in one batch request instead of one LLM call per answer. The contract stores the batch review bytes in `aiReview` and marks the bounty as judged. The AI result is advisory; the owner still chooses the final winner through `finalizeWinner()`.

## Deployment

From the Hardhat workspace:

```bash
cd hardhat
npm install
npx hardhat compile
```

Deploy with your preferred Hardhat script/module or integrate the contract address into the frontend via:

```bash
NEXT_PUBLIC_CONTRACT_ADDRESS=0x...
```

For Ritual Chain, configure RPC/private key through Hardhat variables or environment variables as defined in `hardhat/hardhat.config.ts`.

## Testing

Run the Foundry test suite:

```bash
cd hardhat
forge test -vvv
```

Run Hardhat compilation:

```bash
cd hardhat
npx hardhat compile
```

Run the frontend build:

```bash
cd web
npm install
npm run build
```

## Test Plan

The implemented Foundry suite covers:

- successful commitment
- duplicate commitment rejection
- successful reveal
- invalid salt rejection
- invalid answer rejection
- reveal before reveal phase rejection
- reveal after deadline rejection
- double reveal rejection
- judge before reveal complete rejection
- unauthorized judging rejection
- successful judging
- finalize before judging rejection
- finalize success and payout
- invalid winner index rejection
- unrevealed winner rejection

## Security Considerations

- **Replay protection:** commitments include `bountyId`.
- **Front-running protection:** commitments include `msg.sender`, so a copied commitment cannot be revealed by another wallet.
- **Duplicate prevention:** each participant can commit only once per bounty and exact duplicate commitments are rejected.
- **Invalid reveal protection:** the contract recomputes and compares the hash before storing answers.
- **Phase enforcement:** commitment, reveal, judging, and finalization are gated by deadlines and state.
- **Access control:** only the bounty owner can judge or finalize.
- **Double execution protection:** judging and finalization can happen only once.
- **Payout safety:** `finalizeWinner()` follows Checks-Effects-Interactions and zeroes reward before the external transfer.
- **Large answer control:** answer length is capped to limit storage griefing.

## Assumptions and Limitations

- Plaintext answers become public during the reveal phase in the required commit-reveal track.
- Participants must keep their answer and salt until the reveal phase; losing either makes the commitment unrevealable.
- AI judging is represented by a single batch `llmInput`/review bytes payload. The contract does not parse model output or automatically pay from AI output.
- The human owner remains responsible for selecting the final winner from the valid revealed submissions.
- For a stronger privacy model where answers stay hidden until after judging, see the Ritual-native TEE design in `ARCHITECTURE.md`.
