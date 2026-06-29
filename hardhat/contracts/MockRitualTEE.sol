// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {AdvancedJudgingCoordinator} from "./AdvancedJudgingCoordinator.sol";
import {IRitualJudgeAdapter} from "./interfaces/IRitualJudgeAdapter.sol";

/// @title MockRitualTEE
/// @notice Local fallback adapter that simulates a Ritual TEE batch judging job.
/// @dev The mock never receives plaintext. It records one batch request and lets tests submit
///      hash/reference-only results through the same adapter authorization path used in production.
contract MockRitualTEE is IRitualJudgeAdapter {
    struct BatchJob {
        address requester;
        uint256 bountyId;
        bytes32 encryptedBundleHash;
        uint256 submissionCount;
        bool exists;
        bool completed;
    }

    mapping(bytes32 jobId => BatchJob job) public jobs;

    bytes32 public lastJobId;
    address public lastRequester;
    uint256 public lastBountyId;
    bytes32 public lastEncryptedBundleHash;
    uint256 public lastSubmissionCount;

    event MockBatchJudgingRequested(
        bytes32 indexed jobId,
        address indexed requester,
        uint256 indexed bountyId,
        bytes32 encryptedBundleHash,
        uint256 submissionCount
    );

    event MockBatchJudgingCompleted(
        bytes32 indexed jobId,
        uint256 indexed bountyId,
        uint256 winnerIndex
    );

    error JobNotFound(bytes32 jobId);
    error JobAlreadyCompleted(bytes32 jobId);
    error InvalidCoordinator(address caller, address expected);

    function requestBatchJudging(
        uint256 bountyId,
        bytes32 encryptedBundleHash,
        uint256 submissionCount
    ) external returns (bytes32 jobId) {
        jobId = keccak256(
            abi.encodePacked(address(this), msg.sender, bountyId, encryptedBundleHash, submissionCount)
        );

        jobs[jobId] = BatchJob({
            requester: msg.sender,
            bountyId: bountyId,
            encryptedBundleHash: encryptedBundleHash,
            submissionCount: submissionCount,
            exists: true,
            completed: false
        });

        lastJobId = jobId;
        lastRequester = msg.sender;
        lastBountyId = bountyId;
        lastEncryptedBundleHash = encryptedBundleHash;
        lastSubmissionCount = submissionCount;

        emit MockBatchJudgingRequested(jobId, msg.sender, bountyId, encryptedBundleHash, submissionCount);
    }

    /// @notice Simulates the TEE returning a hash/reference-only batch result to the coordinator.
    function submitMockResult(
        AdvancedJudgingCoordinator coordinator,
        bytes32 jobId,
        bytes32 revealedBundleHash,
        string calldata revealedBundleReference,
        bytes32 rankingHash,
        string calldata rankingReference,
        bytes32 summaryHash,
        string calldata summaryReference,
        uint256 winnerIndex
    ) external {
        BatchJob storage job = jobs[jobId];
        if (!job.exists) revert JobNotFound(jobId);
        if (job.completed) revert JobAlreadyCompleted(jobId);
        if (address(coordinator) != job.requester) {
            revert InvalidCoordinator(address(coordinator), job.requester);
        }

        job.completed = true;
        coordinator.receiveRitualJudgingResult(
            job.bountyId,
            revealedBundleHash,
            revealedBundleReference,
            rankingHash,
            rankingReference,
            summaryHash,
            summaryReference,
            winnerIndex
        );

        emit MockBatchJudgingCompleted(jobId, job.bountyId, winnerIndex);
    }
}
