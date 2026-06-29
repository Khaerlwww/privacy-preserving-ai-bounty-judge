// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IRitualJudgeAdapter} from "./interfaces/IRitualJudgeAdapter.sol";

/// @title EncryptedAIJudge
/// @notice Advanced-track bounty judge that stores encrypted submission metadata only.
/// @dev Plaintext answers are never accepted by this contract. A Ritual TEE adapter is expected
///      to decrypt the off-chain encrypted payloads, run one batch LLM judging request, and call
///      submitJudgingResult() with a result URI/hash and winner index.
contract EncryptedAIJudge {
    uint256 public constant MAX_SUBMISSIONS = 50;
    uint256 public constant MAX_URI_LENGTH = 2_000;

    uint256 public nextBountyId = 1;
    IRitualJudgeAdapter public immutable ritualJudgeAdapter;

    struct EncryptedSubmission {
        address participant;
        bytes32 commitment;
        string encryptedAnswerURI;
        bytes32 encryptedAnswerHash;
    }

    struct EncryptedBounty {
        address owner;
        string title;
        string rubric;
        uint256 reward;
        uint256 submissionDeadline;
        bool judgingRequested;
        bool judgingComplete;
        bool finalized;
        bytes32 encryptedBundleHash;
        bytes32 ritualJobId;
        bytes32 resultHash;
        string resultURI;
        uint256 winnerIndex;
        EncryptedSubmission[] submissions;
    }

    mapping(uint256 bountyId => EncryptedBounty bounty) private bounties;
    mapping(uint256 bountyId => mapping(address participant => uint256 indexPlusOne))
        private submissionIndexPlusOne;
    mapping(uint256 bountyId => mapping(bytes32 commitment => bool used))
        private commitmentUsed;
    mapping(uint256 bountyId => mapping(bytes32 encryptedAnswerHash => bool used))
        private encryptedHashUsed;

    event EncryptedBountyCreated(
        uint256 indexed bountyId,
        address indexed owner,
        string title,
        uint256 reward,
        uint256 submissionDeadline
    );

    event EncryptedSubmissionAccepted(
        uint256 indexed bountyId,
        uint256 indexed submissionIndex,
        address indexed participant,
        bytes32 commitment,
        string encryptedAnswerURI,
        bytes32 encryptedAnswerHash
    );

    event RitualJudgingRequested(
        uint256 indexed bountyId,
        bytes32 indexed ritualJobId,
        bytes32 encryptedBundleHash,
        uint256 submissionCount
    );

    event RitualJudgingResultSubmitted(
        uint256 indexed bountyId,
        bytes32 indexed ritualJobId,
        bytes32 resultHash,
        string resultURI,
        uint256 winnerIndex
    );

    event EncryptedWinnerFinalized(
        uint256 indexed bountyId,
        uint256 indexed winnerIndex,
        address indexed winner,
        uint256 reward
    );

    error InvalidAdapter();
    error BountyNotFound(uint256 bountyId);
    error NotBountyOwner(uint256 bountyId, address caller);
    error NotRitualJudgeAdapter(address caller);
    error RewardRequired();
    error InvalidDeadline();
    error SubmissionClosed();
    error JudgingTooEarly();
    error JudgingAlreadyRequested();
    error JudgingNotRequested();
    error JudgingNotComplete();
    error AlreadyComplete();
    error AlreadyFinalized();
    error EmptyCommitment();
    error DuplicateCommitment();
    error CommitmentAlreadyUsed();
    error TooManySubmissions();
    error EmptyEncryptedAnswerURI();
    error EncryptedAnswerURITooLong();
    error EmptyEncryptedAnswerHash();
    error EncryptedAnswerHashAlreadyUsed();
    error EmptyEncryptedBundleHash();
    error NoEncryptedSubmissions();
    error EmptyResultHash();
    error EmptyResultURI();
    error ResultURITooLong();
    error InvalidWinnerIndex();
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

    modifier onlyAdapter() {
        if (msg.sender != address(ritualJudgeAdapter)) revert NotRitualJudgeAdapter(msg.sender);
        _;
    }

    constructor(IRitualJudgeAdapter adapter) {
        if (address(adapter) == address(0)) revert InvalidAdapter();
        ritualJudgeAdapter = adapter;
    }

    /// @notice Creates an encrypted-submission bounty funded by msg.value.
    function createEncryptedBounty(
        string calldata title,
        string calldata rubric,
        uint256 submissionDeadline
    ) external payable returns (uint256 bountyId) {
        if (msg.value == 0) revert RewardRequired();
        if (submissionDeadline <= _now()) revert InvalidDeadline();

        bountyId = nextBountyId++;
        EncryptedBounty storage bounty = bounties[bountyId];
        bounty.owner = msg.sender;
        bounty.title = title;
        bounty.rubric = rubric;
        bounty.reward = msg.value;
        bounty.submissionDeadline = submissionDeadline;
        bounty.winnerIndex = type(uint256).max;

        emit EncryptedBountyCreated(bountyId, msg.sender, title, msg.value, submissionDeadline);
    }

    /// @notice Stores encrypted submission metadata only; plaintext answers are never accepted.
    /// @param commitment Hash commitment tying participant, bounty, and private answer/salt off-chain.
    /// @param encryptedAnswerURI Off-chain URI/reference to ciphertext encrypted for the Ritual TEE key.
    /// @param encryptedAnswerHash Hash of the ciphertext bytes for integrity verification by the TEE/result bundle.
    function submitEncryptedAnswer(
        uint256 bountyId,
        bytes32 commitment,
        string calldata encryptedAnswerURI,
        bytes32 encryptedAnswerHash
    ) external bountyExists(bountyId) {
        EncryptedBounty storage bounty = bounties[bountyId];

        if (_now() >= bounty.submissionDeadline) revert SubmissionClosed();
        if (bounty.judgingRequested) revert JudgingAlreadyRequested();
        if (bounty.finalized) revert AlreadyFinalized();
        if (commitment == bytes32(0)) revert EmptyCommitment();
        if (submissionIndexPlusOne[bountyId][msg.sender] != 0) revert DuplicateCommitment();
        if (commitmentUsed[bountyId][commitment]) revert CommitmentAlreadyUsed();
        if (bounty.submissions.length >= MAX_SUBMISSIONS) revert TooManySubmissions();
        if (bytes(encryptedAnswerURI).length == 0) revert EmptyEncryptedAnswerURI();
        if (bytes(encryptedAnswerURI).length > MAX_URI_LENGTH) revert EncryptedAnswerURITooLong();
        if (encryptedAnswerHash == bytes32(0)) revert EmptyEncryptedAnswerHash();
        if (encryptedHashUsed[bountyId][encryptedAnswerHash]) {
            revert EncryptedAnswerHashAlreadyUsed();
        }

        bounty.submissions.push(
            EncryptedSubmission({
                participant: msg.sender,
                commitment: commitment,
                encryptedAnswerURI: encryptedAnswerURI,
                encryptedAnswerHash: encryptedAnswerHash
            })
        );

        uint256 submissionIndex = bounty.submissions.length - 1;
        submissionIndexPlusOne[bountyId][msg.sender] = submissionIndex + 1;
        commitmentUsed[bountyId][commitment] = true;
        encryptedHashUsed[bountyId][encryptedAnswerHash] = true;

        emit EncryptedSubmissionAccepted(
            bountyId,
            submissionIndex,
            msg.sender,
            commitment,
            encryptedAnswerURI,
            encryptedAnswerHash
        );
    }

    /// @notice Requests one TEE/LLM batch judging job after submissions close.
    /// @dev `encryptedBundleHash` commits to the ordered list of encryptedAnswerURI/hash entries sent to the TEE.
    function requestRitualJudging(
        uint256 bountyId,
        bytes32 encryptedBundleHash
    ) external bountyExists(bountyId) onlyOwner(bountyId) returns (bytes32 ritualJobId) {
        EncryptedBounty storage bounty = bounties[bountyId];

        if (_now() < bounty.submissionDeadline) revert JudgingTooEarly();
        if (bounty.judgingRequested) revert JudgingAlreadyRequested();
        if (bounty.finalized) revert AlreadyFinalized();
        if (bounty.submissions.length == 0) revert NoEncryptedSubmissions();
        if (encryptedBundleHash == bytes32(0)) revert EmptyEncryptedBundleHash();

        bounty.judgingRequested = true;
        bounty.encryptedBundleHash = encryptedBundleHash;

        ritualJobId = ritualJudgeAdapter.requestBatchJudging(
            bountyId,
            encryptedBundleHash,
            bounty.submissions.length
        );
        bounty.ritualJobId = ritualJobId;

        emit RitualJudgingRequested(
            bountyId,
            ritualJobId,
            encryptedBundleHash,
            bounty.submissions.length
        );
    }

    /// @notice Adapter callback that commits a verifiable batch result.
    /// @dev Result content should include ranking/winner/summary and be hashed as `resultHash`.
    function submitJudgingResult(
        uint256 bountyId,
        bytes32 resultHash,
        string calldata resultURI,
        uint256 winnerIndex
    ) external bountyExists(bountyId) onlyAdapter {
        EncryptedBounty storage bounty = bounties[bountyId];

        if (!bounty.judgingRequested) revert JudgingNotRequested();
        if (bounty.judgingComplete) revert AlreadyComplete();
        if (bounty.finalized) revert AlreadyFinalized();
        if (resultHash == bytes32(0)) revert EmptyResultHash();
        if (bytes(resultURI).length == 0) revert EmptyResultURI();
        if (bytes(resultURI).length > MAX_URI_LENGTH) revert ResultURITooLong();
        if (winnerIndex >= bounty.submissions.length) revert InvalidWinnerIndex();

        bounty.judgingComplete = true;
        bounty.resultHash = resultHash;
        bounty.resultURI = resultURI;
        bounty.winnerIndex = winnerIndex;

        emit RitualJudgingResultSubmitted(
            bountyId,
            bounty.ritualJobId,
            resultHash,
            resultURI,
            winnerIndex
        );
    }

    /// @notice Pays the winner selected by a verifiable adapter-submitted batch result.
    function finalizeWinner(
        uint256 bountyId
    ) external bountyExists(bountyId) onlyOwner(bountyId) {
        EncryptedBounty storage bounty = bounties[bountyId];

        if (!bounty.judgingComplete) revert JudgingNotComplete();
        if (bounty.finalized) revert AlreadyFinalized();
        if (bounty.winnerIndex >= bounty.submissions.length) revert InvalidWinnerIndex();

        bounty.finalized = true;

        address winner = bounty.submissions[bounty.winnerIndex].participant;
        uint256 reward = bounty.reward;
        bounty.reward = 0;

        emit EncryptedWinnerFinalized(bountyId, bounty.winnerIndex, winner, reward);

        (bool ok, ) = payable(winner).call{value: reward}("");
        if (!ok) revert PaymentFailed();
    }

    function getEncryptedBounty(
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
            bool judgingRequested,
            bool judgingComplete,
            bool finalized,
            bytes32 encryptedBundleHash,
            bytes32 ritualJobId,
            bytes32 resultHash,
            string memory resultURI,
            uint256 winnerIndex,
            uint256 submissionCount
        )
    {
        EncryptedBounty storage bounty = bounties[bountyId];
        return (
            bounty.owner,
            bounty.title,
            bounty.rubric,
            bounty.reward,
            bounty.submissionDeadline,
            bounty.judgingRequested,
            bounty.judgingComplete,
            bounty.finalized,
            bounty.encryptedBundleHash,
            bounty.ritualJobId,
            bounty.resultHash,
            bounty.resultURI,
            bounty.winnerIndex,
            bounty.submissions.length
        );
    }

    function getEncryptedSubmission(
        uint256 bountyId,
        uint256 index
    )
        external
        view
        bountyExists(bountyId)
        returns (
            address participant,
            bytes32 commitment,
            string memory encryptedAnswerURI,
            bytes32 encryptedAnswerHash
        )
    {
        EncryptedBounty storage bounty = bounties[bountyId];
        if (index >= bounty.submissions.length) revert InvalidWinnerIndex();
        EncryptedSubmission storage submission = bounty.submissions[index];
        return (
            submission.participant,
            submission.commitment,
            submission.encryptedAnswerURI,
            submission.encryptedAnswerHash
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

    function _now() internal view returns (uint256) {
        return block.timestamp > 1_000_000_000_000
            ? block.timestamp / 1000
            : block.timestamp;
    }
}
