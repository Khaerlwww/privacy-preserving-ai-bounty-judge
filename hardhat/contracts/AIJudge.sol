// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title Privacy-Preserving AI Bounty Judge
/// @notice Commit-reveal bounty contract that hides submissions until the reveal phase.
/// @dev Commitments must be generated off-chain as
///      keccak256(abi.encodePacked(answer, salt, submitter, bountyId)).
contract AIJudge {
    uint256 public constant MAX_SUBMISSIONS = 10;
    uint256 public constant MAX_ANSWER_LENGTH = 2_000;

    uint256 public nextBountyId = 1;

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

    mapping(uint256 bountyId => Bounty bounty) private bounties;
    mapping(uint256 bountyId => mapping(address participant => uint256 indexPlusOne))
        private submissionIndexPlusOne;
    mapping(uint256 bountyId => mapping(bytes32 commitment => bool used))
        private commitmentUsed;

    event BountyCreated(
        uint256 indexed bountyId,
        address indexed owner,
        string title,
        uint256 reward,
        uint256 submissionDeadline,
        uint256 revealDeadline
    );

    event CommitmentSubmitted(
        uint256 indexed bountyId,
        uint256 indexed submissionIndex,
        address indexed submitter,
        bytes32 commitment
    );

    event AnswerRevealed(
        uint256 indexed bountyId,
        uint256 indexed submissionIndex,
        address indexed submitter,
        bytes32 commitment
    );

    event JudgingStarted(
        uint256 indexed bountyId,
        uint256 revealedSubmissionCount,
        bytes llmInput
    );

    event JudgingCompleted(
        uint256 indexed bountyId,
        bytes aiReview
    );

    event WinnerSelected(
        uint256 indexed bountyId,
        uint256 indexed winnerIndex,
        address indexed winner
    );

    event WinnerFinalized(
        uint256 indexed bountyId,
        uint256 indexed winnerIndex,
        address indexed winner,
        uint256 reward
    );

    error BountyNotFound(uint256 bountyId);
    error NotBountyOwner(uint256 bountyId, address caller);
    error RewardRequired();
    error InvalidDeadline();
    error SubmissionClosed();
    error RevealNotStarted();
    error RevealClosed();
    error AlreadyJudged();
    error AlreadyFinalized();
    error EmptyCommitment();
    error DuplicateCommitment();
    error CommitmentAlreadyUsed();
    error TooManySubmissions();
    error AnswerTooLong();
    error NoCommitment();
    error AlreadyRevealed();
    error InvalidReveal();
    error RevealPhaseNotComplete();
    error NoRevealedSubmissions();
    error JudgingNotComplete();
    error InvalidWinnerIndex();
    error WinnerNotRevealed();
    error PaymentFailed();

    modifier bountyExists(uint256 bountyId) {
        if (bounties[bountyId].owner == address(0)) revert BountyNotFound(bountyId);
        _;
    }

    modifier onlyOwner(uint256 bountyId) {
        if (msg.sender != bounties[bountyId].owner) {
            revert NotBountyOwner(bountyId, msg.sender);
        }
        _;
    }

    /// @notice Creates a bounty funded by msg.value.
    /// @param title Human-readable bounty title.
    /// @param rubric Judging rubric used by the AI/human owner.
    /// @param submissionDeadline Unix timestamp in seconds when commitment submissions close.
    /// @param revealDeadline Unix timestamp in seconds when answer reveals close.
    function createBounty(
        string calldata title,
        string calldata rubric,
        uint256 submissionDeadline,
        uint256 revealDeadline
    ) external payable returns (uint256 bountyId) {
        if (msg.value == 0) revert RewardRequired();
        if (submissionDeadline <= _now() || revealDeadline <= submissionDeadline) {
            revert InvalidDeadline();
        }

        bountyId = nextBountyId++;

        Bounty storage bounty = bounties[bountyId];
        bounty.owner = msg.sender;
        bounty.title = title;
        bounty.rubric = rubric;
        bounty.reward = msg.value;
        bounty.submissionDeadline = submissionDeadline;
        bounty.revealDeadline = revealDeadline;
        bounty.winnerIndex = type(uint256).max;

        emit BountyCreated(
            bountyId,
            msg.sender,
            title,
            msg.value,
            submissionDeadline,
            revealDeadline
        );
    }

    /// @notice Submits a hidden answer commitment during the submission phase.
    /// @dev The plaintext answer and salt must remain off-chain until revealAnswer().
    function submitCommitment(
        uint256 bountyId,
        bytes32 commitment
    ) external bountyExists(bountyId) {
        Bounty storage bounty = bounties[bountyId];

        if (_now() >= bounty.submissionDeadline) revert SubmissionClosed();
        if (bounty.judged || bounty.judgingStarted) revert AlreadyJudged();
        if (bounty.finalized) revert AlreadyFinalized();
        if (commitment == bytes32(0)) revert EmptyCommitment();
        if (submissionIndexPlusOne[bountyId][msg.sender] != 0) {
            revert DuplicateCommitment();
        }
        if (commitmentUsed[bountyId][commitment]) revert CommitmentAlreadyUsed();
        if (bounty.submissions.length >= MAX_SUBMISSIONS) revert TooManySubmissions();

        bounty.submissions.push(
            Submission({
                submitter: msg.sender,
                commitment: commitment,
                revealed: false,
                answer: ""
            })
        );

        uint256 submissionIndex = bounty.submissions.length - 1;
        submissionIndexPlusOne[bountyId][msg.sender] = submissionIndex + 1;
        commitmentUsed[bountyId][commitment] = true;

        emit CommitmentSubmitted(bountyId, submissionIndex, msg.sender, commitment);
    }

    /// @notice Reveals the answer and salt after the submission phase.
    /// @dev Reverts unless keccak256(answer, salt, msg.sender, bountyId) matches the stored commitment.
    function revealAnswer(
        uint256 bountyId,
        string calldata answer,
        bytes32 salt
    ) external bountyExists(bountyId) {
        Bounty storage bounty = bounties[bountyId];

        if (_now() < bounty.submissionDeadline) revert RevealNotStarted();
        if (_now() >= bounty.revealDeadline) revert RevealClosed();
        if (bounty.judged || bounty.judgingStarted) revert AlreadyJudged();
        if (bounty.finalized) revert AlreadyFinalized();
        if (bytes(answer).length > MAX_ANSWER_LENGTH) revert AnswerTooLong();

        uint256 indexPlusOne = submissionIndexPlusOne[bountyId][msg.sender];
        if (indexPlusOne == 0) revert NoCommitment();

        uint256 submissionIndex = indexPlusOne - 1;
        Submission storage submission = bounty.submissions[submissionIndex];
        if (submission.revealed) revert AlreadyRevealed();

        bytes32 expectedCommitment = computeCommitment(
            bountyId,
            answer,
            salt,
            msg.sender
        );
        if (expectedCommitment != submission.commitment) revert InvalidReveal();

        submission.revealed = true;
        submission.answer = answer;
        bounty.revealedCount++;

        emit AnswerRevealed(
            bountyId,
            submissionIndex,
            msg.sender,
            submission.commitment
        );
    }

    /// @notice Starts and completes batch AI judging for all valid revealed answers.
    /// @dev `llmInput` should be prepared off-chain from revealed submissions only. This contract stores
    ///      the returned/review bytes so the owner can finalize based on a batch result.
    function judgeAll(
        uint256 bountyId,
        bytes calldata llmInput
    ) external bountyExists(bountyId) onlyOwner(bountyId) {
        Bounty storage bounty = bounties[bountyId];

        if (_now() < bounty.revealDeadline) revert RevealPhaseNotComplete();
        if (bounty.judged || bounty.judgingStarted) revert AlreadyJudged();
        if (bounty.finalized) revert AlreadyFinalized();
        if (bounty.revealedCount == 0) revert NoRevealedSubmissions();

        bounty.judgingStarted = true;
        emit JudgingStarted(bountyId, bounty.revealedCount, llmInput);

        // The workshop frontend/Ritual service prepares one batch request for all revealed answers.
        // On generic EVM chains we store the returned review bytes instead of calling a chain-specific precompile.
        bounty.aiReview = llmInput;
        bounty.judged = true;

        emit JudgingCompleted(bountyId, llmInput);
    }

    /// @notice Finalizes exactly one revealed winner and pays the bounty reward.
    /// @param winnerIndex Index in the original submissions array returned by getSubmission().
    function finalizeWinner(
        uint256 bountyId,
        uint256 winnerIndex
    ) external bountyExists(bountyId) onlyOwner(bountyId) {
        Bounty storage bounty = bounties[bountyId];

        if (!bounty.judged) revert JudgingNotComplete();
        if (bounty.finalized) revert AlreadyFinalized();
        if (winnerIndex >= bounty.submissions.length) revert InvalidWinnerIndex();
        if (!bounty.submissions[winnerIndex].revealed) revert WinnerNotRevealed();

        bounty.finalized = true;
        bounty.winnerIndex = winnerIndex;

        address winner = bounty.submissions[winnerIndex].submitter;
        uint256 reward = bounty.reward;
        bounty.reward = 0;

        emit WinnerSelected(bountyId, winnerIndex, winner);
        emit WinnerFinalized(bountyId, winnerIndex, winner, reward);

        (bool ok, ) = payable(winner).call{value: reward}("");
        if (!ok) revert PaymentFailed();
    }

    function getBounty(
        uint256 bountyId
    )
        external
        view
        bountyExists(bountyId)
        returns (
            address owner,
            string memory title,
            string memory rubric,
            uint256 reward,
            uint256 submissionDeadline,
            uint256 revealDeadline,
            bool judged,
            bool finalized,
            uint256 submissionCount,
            uint256 revealedCount,
            uint256 winnerIndex,
            bytes memory aiReview
        )
    {
        Bounty storage bounty = bounties[bountyId];

        return (
            bounty.owner,
            bounty.title,
            bounty.rubric,
            bounty.reward,
            bounty.submissionDeadline,
            bounty.revealDeadline,
            bounty.judged,
            bounty.finalized,
            bounty.submissions.length,
            bounty.revealedCount,
            bounty.winnerIndex,
            bounty.aiReview
        );
    }

    function getSubmission(
        uint256 bountyId,
        uint256 index
    )
        external
        view
        bountyExists(bountyId)
        returns (
            address submitter,
            bytes32 commitment,
            bool revealed,
            string memory answer
        )
    {
        Bounty storage bounty = bounties[bountyId];
        if (index >= bounty.submissions.length) revert InvalidWinnerIndex();

        Submission storage submission = bounty.submissions[index];
        return (
            submission.submitter,
            submission.commitment,
            submission.revealed,
            submission.answer
        );
    }

    function getSubmissionIndex(
        uint256 bountyId,
        address participant
    ) external view bountyExists(bountyId) returns (uint256 index, bool exists) {
        uint256 indexPlusOne = submissionIndexPlusOne[bountyId][participant];
        if (indexPlusOne == 0) return (0, false);
        return (indexPlusOne - 1, true);
    }

    function computeCommitment(
        uint256 bountyId,
        string calldata answer,
        bytes32 salt,
        address submitter
    ) public pure returns (bytes32) {
        return keccak256(abi.encodePacked(answer, salt, submitter, bountyId));
    }

    function _now() internal view returns (uint256) {
        return block.timestamp > 1_000_000_000_000
            ? block.timestamp / 1000
            : block.timestamp;
    }
}
