// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {EncryptedSubmissionRegistry} from "./EncryptedSubmissionRegistry.sol";
import {IRitualJudgeAdapter} from "./interfaces/IRitualJudgeAdapter.sol";

/// @title AdvancedJudgingCoordinator
/// @notice Advanced-track coordinator for Ritual TEE hidden submissions and human-in-the-loop finalization.
/// @dev The coordinator never stores plaintext answers. It stores only encrypted references, hashes,
///      result references/hashes, and final winner metadata. AI recommends; the owner finalizes.
contract AdvancedJudgingCoordinator {
    uint256 public constant MAX_REFERENCE_LENGTH = 2_000;
    uint256 public nextBountyId = 1;

    EncryptedSubmissionRegistry public immutable registry;
    IRitualJudgeAdapter public immutable ritualJudgeAdapter;

    struct AdvancedBounty {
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
        bytes32 revealedBundleHash;
        string revealedBundleReference;
        bytes32 rankingHash;
        string rankingReference;
        bytes32 summaryHash;
        string summaryReference;
        uint256 winnerIndex;
        address winner;
    }

    mapping(uint256 bountyId => AdvancedBounty bounty) private bounties;

    event AdvancedBountyCreated(
        uint256 indexed bountyId,
        address indexed owner,
        string title,
        uint256 reward,
        uint256 submissionDeadline
    );

    event EncryptedReferenceSubmitted(
        uint256 indexed bountyId,
        uint256 indexed submissionIndex,
        address indexed participant,
        bytes32 commitment,
        string encryptedSubmissionReference,
        bytes32 submissionHash
    );

    event BatchJudgingRequested(
        uint256 indexed bountyId,
        bytes32 indexed ritualJobId,
        bytes32 encryptedBundleHash,
        uint256 submissionCount
    );

    event BatchJudgingResultReceived(
        uint256 indexed bountyId,
        bytes32 indexed ritualJobId,
        bytes32 revealedBundleHash,
        string revealedBundleReference,
        bytes32 rankingHash,
        string rankingReference,
        bytes32 summaryHash,
        string summaryReference,
        uint256 winnerIndex
    );

    event AdvancedWinnerFinalized(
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
    error JudgingNotComplete();
    error AlreadyFinalized();
    error NoEncryptedSubmissions();
    error InvalidBundleHash();
    error EmptyHash();
    error EmptyReference();
    error ReferenceTooLong();
    error InvalidWinnerIndex();
    error PaymentFailed();

    modifier bountyExists(uint256 bountyId) {
        if (bounties[bountyId].owner == address(0)) revert BountyNotFound(bountyId);
        _;
    }

    modifier onlyOwner(uint256 bountyId) {
        if (msg.sender != bounties[bountyId].owner) revert NotBountyOwner(bountyId, msg.sender);
        _;
    }

    modifier onlyAdapter() {
        if (msg.sender != address(ritualJudgeAdapter)) revert NotRitualJudgeAdapter(msg.sender);
        _;
    }

    constructor(IRitualJudgeAdapter adapter) {
        if (address(adapter) == address(0)) revert InvalidAdapter();
        ritualJudgeAdapter = adapter;
        registry = new EncryptedSubmissionRegistry(address(this));
    }

    /// @notice Creates an advanced encrypted-submission bounty funded by msg.value.
    function createAdvancedBounty(
        string calldata title,
        string calldata rubric,
        uint256 submissionDeadline
    ) external payable returns (uint256 bountyId) {
        if (msg.value == 0) revert RewardRequired();
        if (submissionDeadline <= _now()) revert InvalidDeadline();

        bountyId = nextBountyId++;
        AdvancedBounty storage bounty = bounties[bountyId];
        bounty.owner = msg.sender;
        bounty.title = title;
        bounty.rubric = rubric;
        bounty.reward = msg.value;
        bounty.submissionDeadline = submissionDeadline;
        bounty.winnerIndex = type(uint256).max;

        emit AdvancedBountyCreated(bountyId, msg.sender, title, msg.value, submissionDeadline);
    }

    /// @notice Submits encrypted answer metadata. No plaintext answer is accepted or stored.
    function submitEncryptedReference(
        uint256 bountyId,
        bytes32 commitment,
        string calldata encryptedSubmissionReference,
        bytes32 submissionHash
    ) external bountyExists(bountyId) returns (uint256 submissionIndex) {
        AdvancedBounty storage bounty = bounties[bountyId];
        if (_now() >= bounty.submissionDeadline) revert SubmissionClosed();
        if (bounty.judgingRequested) revert JudgingAlreadyRequested();
        if (bounty.finalized) revert AlreadyFinalized();

        submissionIndex = registry.registerSubmission(
            bountyId,
            msg.sender,
            commitment,
            encryptedSubmissionReference,
            submissionHash
        );

        emit EncryptedReferenceSubmitted(
            bountyId,
            submissionIndex,
            msg.sender,
            commitment,
            encryptedSubmissionReference,
            submissionHash
        );
    }

    /// @notice Requests exactly one batch TEE judging job over all encrypted submissions.
    /// @dev `expectedEncryptedBundleHash` must match the registry-computed ordered bundle hash.
    function requestBatchJudging(
        uint256 bountyId,
        bytes32 expectedEncryptedBundleHash
    ) external bountyExists(bountyId) onlyOwner(bountyId) returns (bytes32 ritualJobId) {
        AdvancedBounty storage bounty = bounties[bountyId];
        if (_now() < bounty.submissionDeadline) revert JudgingTooEarly();
        if (bounty.judgingRequested) revert JudgingAlreadyRequested();
        if (bounty.finalized) revert AlreadyFinalized();

        uint256 count = registry.submissionCount(bountyId);
        if (count == 0) revert NoEncryptedSubmissions();

        bytes32 actualBundleHash = registry.computeEncryptedBundleHash(bountyId);
        if (expectedEncryptedBundleHash == bytes32(0) || expectedEncryptedBundleHash != actualBundleHash) {
            revert InvalidBundleHash();
        }

        bounty.judgingRequested = true;
        bounty.encryptedBundleHash = actualBundleHash;
        registry.markAllSubmissions(bountyId, EncryptedSubmissionRegistry.SubmissionStatus.JudgingRequested);

        ritualJobId = ritualJudgeAdapter.requestBatchJudging(bountyId, actualBundleHash, count);
        bounty.ritualJobId = ritualJobId;

        emit BatchJudgingRequested(bountyId, ritualJobId, actualBundleHash, count);
    }

    /// @notice Adapter callback with references/hashes for the final reveal bundle, ranking, and summary.
    /// @dev The bundle/ranking/summary bodies remain off-chain. Only hashes and references are stored.
    function receiveRitualJudgingResult(
        uint256 bountyId,
        bytes32 revealedBundleHash,
        string calldata revealedBundleReference,
        bytes32 rankingHash,
        string calldata rankingReference,
        bytes32 summaryHash,
        string calldata summaryReference,
        uint256 winnerIndex
    ) external bountyExists(bountyId) onlyAdapter {
        AdvancedBounty storage bounty = bounties[bountyId];
        if (!bounty.judgingRequested || bounty.judgingComplete) revert JudgingNotComplete();
        if (bounty.finalized) revert AlreadyFinalized();
        if (winnerIndex >= registry.submissionCount(bountyId)) revert InvalidWinnerIndex();

        _validateHashAndReference(revealedBundleHash, revealedBundleReference);
        _validateHashAndReference(rankingHash, rankingReference);
        _validateHashAndReference(summaryHash, summaryReference);

        bounty.judgingComplete = true;
        bounty.revealedBundleHash = revealedBundleHash;
        bounty.revealedBundleReference = revealedBundleReference;
        bounty.rankingHash = rankingHash;
        bounty.rankingReference = rankingReference;
        bounty.summaryHash = summaryHash;
        bounty.summaryReference = summaryReference;
        bounty.winnerIndex = winnerIndex;

        (address participant, , , , ) = registry.getSubmission(bountyId, winnerIndex);
        bounty.winner = participant;
        registry.markAllSubmissions(bountyId, EncryptedSubmissionRegistry.SubmissionStatus.Judged);

        emit BatchJudgingResultReceived(
            bountyId,
            bounty.ritualJobId,
            revealedBundleHash,
            revealedBundleReference,
            rankingHash,
            rankingReference,
            summaryHash,
            summaryReference,
            winnerIndex
        );
    }

    /// @notice Human-in-the-loop finalization. AI recommends; owner explicitly pays.
    function finalizeWinner(uint256 bountyId) external bountyExists(bountyId) onlyOwner(bountyId) {
        AdvancedBounty storage bounty = bounties[bountyId];
        if (!bounty.judgingComplete) revert JudgingNotComplete();
        if (bounty.finalized) revert AlreadyFinalized();
        if (bounty.winner == address(0)) revert InvalidWinnerIndex();

        bounty.finalized = true;
        uint256 reward = bounty.reward;
        bounty.reward = 0;

        emit AdvancedWinnerFinalized(bountyId, bounty.winnerIndex, bounty.winner, reward);

        (bool ok, ) = payable(bounty.winner).call{value: reward}("");
        if (!ok) revert PaymentFailed();
    }

    function getAdvancedBountyCore(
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
            uint256 submissionCount
        )
    {
        AdvancedBounty storage bounty = bounties[bountyId];
        return (
            bounty.owner,
            bounty.title,
            bounty.rubric,
            bounty.reward,
            bounty.submissionDeadline,
            bounty.judgingRequested,
            bounty.judgingComplete,
            bounty.finalized,
            registry.submissionCount(bountyId)
        );
    }

    function getAdvancedJudgingResult(
        uint256 bountyId
    )
        external
        view
        bountyExists(bountyId)
        returns (
            bytes32 encryptedBundleHash,
            bytes32 ritualJobId,
            bytes32 revealedBundleHash,
            string memory revealedBundleReference,
            bytes32 rankingHash,
            string memory rankingReference,
            bytes32 summaryHash,
            string memory summaryReference,
            uint256 winnerIndex,
            address winner
        )
    {
        AdvancedBounty storage bounty = bounties[bountyId];
        return (
            bounty.encryptedBundleHash,
            bounty.ritualJobId,
            bounty.revealedBundleHash,
            bounty.revealedBundleReference,
            bounty.rankingHash,
            bounty.rankingReference,
            bounty.summaryHash,
            bounty.summaryReference,
            bounty.winnerIndex,
            bounty.winner
        );
    }

    function computeCommitment(
        uint256 bountyId,
        string calldata answer,
        bytes32 salt,
        address participant
    ) external pure returns (bytes32) {
        return keccak256(abi.encodePacked(answer, salt, participant, bountyId));
    }

    function _validateHashAndReference(bytes32 hashValue, string calldata contentReference) internal pure {
        if (hashValue == bytes32(0)) revert EmptyHash();
        if (bytes(contentReference).length == 0) revert EmptyReference();
        if (bytes(contentReference).length > MAX_REFERENCE_LENGTH) revert ReferenceTooLong();
    }

    function _now() internal view returns (uint256) {
        return block.timestamp > 1_000_000_000_000 ? block.timestamp / 1000 : block.timestamp;
    }
}
