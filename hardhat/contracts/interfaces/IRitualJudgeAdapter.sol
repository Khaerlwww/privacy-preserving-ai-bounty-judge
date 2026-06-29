// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title IRitualJudgeAdapter
/// @notice Minimal adapter boundary between the on-chain bounty contract and a Ritual TEE judging workflow.
/// @dev Production adapters can wrap Ritual precompiles, a TEE attestation verifier, or an oracle-style callback.
interface IRitualJudgeAdapter {
    /// @notice Requests one batch judging job for encrypted submissions.
    /// @param bountyId Bounty identifier in the calling contract.
    /// @param encryptedBundleHash Hash committing to the ordered encrypted submission bundle sent to the TEE.
    /// @param submissionCount Number of encrypted submissions in the bundle.
    /// @return jobId Adapter-specific job id used to correlate the TEE callback/result.
    function requestBatchJudging(
        uint256 bountyId,
        bytes32 encryptedBundleHash,
        uint256 submissionCount
    ) external returns (bytes32 jobId);
}
