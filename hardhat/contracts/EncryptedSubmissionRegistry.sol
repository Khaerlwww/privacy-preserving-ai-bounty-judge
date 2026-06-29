// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title EncryptedSubmissionRegistry
/// @notice Advanced-track storage module for encrypted submission metadata.
/// @dev This registry deliberately stores ciphertext references/hashes only. It never accepts
///      plaintext answers or salts. A coordinator contract owns lifecycle and reward logic.
contract EncryptedSubmissionRegistry {
    uint256 public constant MAX_REFERENCE_LENGTH = 2_000;
    uint256 public constant MAX_SUBMISSIONS_PER_BOUNTY = 50;

    enum SubmissionStatus {
        None,
        Submitted,
        JudgingRequested,
        Judged
    }

    struct EncryptedSubmission {
        uint256 bountyId;
        address participant;
        bytes32 commitment;
        string encryptedSubmissionReference;
        bytes32 submissionHash;
        SubmissionStatus submissionStatus;
    }

    address public immutable coordinator;

    mapping(uint256 bountyId => EncryptedSubmission[] submissions) private submissionsByBounty;
    mapping(uint256 bountyId => mapping(address participant => uint256 indexPlusOne))
        private participantIndexPlusOne;
    mapping(uint256 bountyId => mapping(bytes32 commitment => bool used)) private commitmentUsed;
    mapping(uint256 bountyId => mapping(bytes32 submissionHash => bool used)) private submissionHashUsed;

    event EncryptedSubmissionRegistered(
        uint256 indexed bountyId,
        uint256 indexed submissionIndex,
        address indexed participant,
        bytes32 commitment,
        string encryptedSubmissionReference,
        bytes32 submissionHash
    );

    event SubmissionStatusUpdated(
        uint256 indexed bountyId,
        uint256 indexed submissionIndex,
        SubmissionStatus status
    );

    error NotCoordinator(address caller);
    error EmptyCommitment();
    error DuplicateCommitment();
    error CommitmentAlreadyUsed();
    error TooManySubmissions();
    error EmptyEncryptedSubmissionReference();
    error EncryptedSubmissionReferenceTooLong();
    error EmptySubmissionHash();
    error SubmissionHashAlreadyUsed();
    error SubmissionNotFound(uint256 bountyId, uint256 index);
    error InvalidParticipant();

    modifier onlyCoordinator() {
        if (msg.sender != coordinator) revert NotCoordinator(msg.sender);
        _;
    }

    constructor(address coordinator_) {
        if (coordinator_ == address(0)) revert InvalidParticipant();
        coordinator = coordinator_;
    }

    /// @notice Registers one encrypted submission. Plaintext answers are not accepted.
    function registerSubmission(
        uint256 bountyId,
        address participant,
        bytes32 commitment,
        string calldata encryptedSubmissionReference,
        bytes32 submissionHash
    ) external onlyCoordinator returns (uint256 submissionIndex) {
        if (participant == address(0)) revert InvalidParticipant();
        if (commitment == bytes32(0)) revert EmptyCommitment();
        if (participantIndexPlusOne[bountyId][participant] != 0) revert DuplicateCommitment();
        if (commitmentUsed[bountyId][commitment]) revert CommitmentAlreadyUsed();
        if (submissionsByBounty[bountyId].length >= MAX_SUBMISSIONS_PER_BOUNTY) {
            revert TooManySubmissions();
        }
        if (bytes(encryptedSubmissionReference).length == 0) {
            revert EmptyEncryptedSubmissionReference();
        }
        if (bytes(encryptedSubmissionReference).length > MAX_REFERENCE_LENGTH) {
            revert EncryptedSubmissionReferenceTooLong();
        }
        if (submissionHash == bytes32(0)) revert EmptySubmissionHash();
        if (submissionHashUsed[bountyId][submissionHash]) revert SubmissionHashAlreadyUsed();

        submissionsByBounty[bountyId].push(
            EncryptedSubmission({
                bountyId: bountyId,
                participant: participant,
                commitment: commitment,
                encryptedSubmissionReference: encryptedSubmissionReference,
                submissionHash: submissionHash,
                submissionStatus: SubmissionStatus.Submitted
            })
        );

        submissionIndex = submissionsByBounty[bountyId].length - 1;
        participantIndexPlusOne[bountyId][participant] = submissionIndex + 1;
        commitmentUsed[bountyId][commitment] = true;
        submissionHashUsed[bountyId][submissionHash] = true;

        emit EncryptedSubmissionRegistered(
            bountyId,
            submissionIndex,
            participant,
            commitment,
            encryptedSubmissionReference,
            submissionHash
        );
    }

    /// @notice Marks all submissions for a bounty with the same lifecycle status.
    function markAllSubmissions(
        uint256 bountyId,
        SubmissionStatus status
    ) external onlyCoordinator {
        uint256 count = submissionsByBounty[bountyId].length;
        for (uint256 i = 0; i < count; i++) {
            submissionsByBounty[bountyId][i].submissionStatus = status;
            emit SubmissionStatusUpdated(bountyId, i, status);
        }
    }

    function computeEncryptedBundleHash(uint256 bountyId) external view returns (bytes32) {
        uint256 count = submissionsByBounty[bountyId].length;
        bytes32 rollingHash = keccak256(abi.encodePacked("ENCRYPTED_BUNDLE_V1", bountyId, count));
        for (uint256 i = 0; i < count; i++) {
            EncryptedSubmission storage submission = submissionsByBounty[bountyId][i];
            rollingHash = keccak256(
                abi.encode(
                    rollingHash,
                    i,
                    submission.participant,
                    submission.commitment,
                    keccak256(bytes(submission.encryptedSubmissionReference)),
                    submission.submissionHash
                )
            );
        }
        return rollingHash;
    }

    function submissionCount(uint256 bountyId) external view returns (uint256) {
        return submissionsByBounty[bountyId].length;
    }

    function getSubmission(
        uint256 bountyId,
        uint256 index
    )
        external
        view
        returns (
            address participant,
            bytes32 commitment,
            string memory encryptedSubmissionReference,
            bytes32 submissionHash,
            SubmissionStatus submissionStatus
        )
    {
        if (index >= submissionsByBounty[bountyId].length) revert SubmissionNotFound(bountyId, index);
        EncryptedSubmission storage submission = submissionsByBounty[bountyId][index];
        return (
            submission.participant,
            submission.commitment,
            submission.encryptedSubmissionReference,
            submission.submissionHash,
            submission.submissionStatus
        );
    }

    function getParticipantIndex(
        uint256 bountyId,
        address participant
    ) external view returns (uint256 index, bool exists) {
        uint256 indexPlusOne = participantIndexPlusOne[bountyId][participant];
        if (indexPlusOne == 0) return (0, false);
        return (indexPlusOne - 1, true);
    }
}
