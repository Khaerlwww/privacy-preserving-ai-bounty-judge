// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {AIJudge} from "../contracts/AIJudge.sol";
import {AdvancedJudgingCoordinator} from "../contracts/AdvancedJudgingCoordinator.sol";
import {EncryptedSubmissionRegistry} from "../contracts/EncryptedSubmissionRegistry.sol";
import {MockRitualTEE} from "../contracts/MockRitualTEE.sol";

contract AdvancedJudgingCoordinatorTest is Test {
    AIJudge private requiredJudge;
    MockRitualTEE private tee;
    AdvancedJudgingCoordinator private coordinator;
    EncryptedSubmissionRegistry private registry;

    address private owner = address(0xA11CE);
    address private alice = address(0xB0B);
    address private bob = address(0xCAFE);
    address private mallory = address(0xBAD);

    uint256 private constant START = 1_700_000_000;
    uint256 private constant SUBMISSION_DEADLINE = START + 1 days;
    uint256 private constant REWARD = 1 ether;

    uint256 private bountyId;

    function setUp() public {
        vm.warp(START);
        requiredJudge = new AIJudge();
        tee = new MockRitualTEE();
        coordinator = new AdvancedJudgingCoordinator(tee);
        registry = coordinator.registry();

        vm.deal(owner, 100 ether);
        vm.deal(alice, 10 ether);
        vm.deal(bob, 10 ether);
        vm.deal(mallory, 10 ether);

        vm.prank(owner);
        bountyId = coordinator.createAdvancedBounty{value: REWARD}(
            "TEE bounty",
            "Judge every encrypted answer in one batch",
            SUBMISSION_DEADLINE
        );
    }

    // ---------------------------------------------------------------------
    // Encrypted metadata submission
    // ---------------------------------------------------------------------

    function testEncryptedReferenceSubmission() public {
        bytes32 commitment = _commitment("alice-answer", _salt("alice"), alice);
        bytes32 submissionHash = keccak256(bytes("ciphertext-alice"));

        vm.expectEmit(true, true, true, true);
        emit AdvancedJudgingCoordinator.EncryptedReferenceSubmitted(
            bountyId,
            0,
            alice,
            commitment,
            "ipfs://encrypted/alice",
            submissionHash
        );

        vm.prank(alice);
        uint256 index = coordinator.submitEncryptedReference(
            bountyId,
            commitment,
            "ipfs://encrypted/alice",
            submissionHash
        );

        assertEq(index, 0);

        (
            address participant,
            bytes32 storedCommitment,
            string memory encryptedRef,
            bytes32 storedHash,
            EncryptedSubmissionRegistry.SubmissionStatus status
        ) = registry.getSubmission(bountyId, 0);

        assertEq(participant, alice);
        assertEq(storedCommitment, commitment);
        assertEq(encryptedRef, "ipfs://encrypted/alice");
        assertEq(storedHash, submissionHash);
        assertEq(uint256(status), uint256(EncryptedSubmissionRegistry.SubmissionStatus.Submitted));
    }

    function testPlaintextNeverStoredInAdvancedContracts() public {
        string memory plaintext = "private plaintext answer";
        _submitEncrypted(alice, plaintext, "ipfs://encrypted/alice", "ciphertext-alice");

        (, bytes32 storedCommitment, string memory encryptedRef, bytes32 storedHash, ) =
            registry.getSubmission(bountyId, 0);

        assertEq(storedCommitment, _commitment(plaintext, _salt("alice"), alice));
        assertEq(encryptedRef, "ipfs://encrypted/alice");
        assertEq(storedHash, keccak256(bytes("ciphertext-alice")));
        assertNotEq(keccak256(bytes(encryptedRef)), keccak256(bytes(plaintext)));
    }

    function testDuplicateCommitmentAndSubmissionHashRejected() public {
        _submitEncrypted(alice, "alice-answer", "ipfs://encrypted/alice", "ciphertext-alice");

        vm.prank(alice);
        vm.expectRevert(EncryptedSubmissionRegistry.DuplicateCommitment.selector);
        coordinator.submitEncryptedReference(
            bountyId,
            _commitment("other", _salt("alice-other"), alice),
            "ipfs://encrypted/alice2",
            keccak256(bytes("ciphertext-alice2"))
        );

        vm.prank(bob);
        vm.expectRevert(EncryptedSubmissionRegistry.SubmissionHashAlreadyUsed.selector);
        coordinator.submitEncryptedReference(
            bountyId,
            _commitment("bob-answer", _salt("bob"), bob),
            "ipfs://encrypted/bob",
            keccak256(bytes("ciphertext-alice"))
        );
    }

    function testEarlyAndLateEncryptedSubmissionGuards() public {
        vm.warp(SUBMISSION_DEADLINE);
        vm.prank(alice);
        vm.expectRevert(AdvancedJudgingCoordinator.SubmissionClosed.selector);
        coordinator.submitEncryptedReference(
            bountyId,
            _commitment("alice-answer", _salt("alice"), alice),
            "ipfs://encrypted/alice",
            keccak256(bytes("ciphertext-alice"))
        );
    }

    // ---------------------------------------------------------------------
    // Batch judging request and adapter authorization
    // ---------------------------------------------------------------------

    function testUnauthorizedJudgingAndInvalidBundleRejected() public {
        _submitEncrypted(alice, "alice-answer", "ipfs://encrypted/alice", "ciphertext-alice");
        vm.warp(SUBMISSION_DEADLINE);
        bytes32 actualBundleHash = registry.computeEncryptedBundleHash(bountyId);

        vm.prank(mallory);
        vm.expectRevert(
            abi.encodeWithSelector(AdvancedJudgingCoordinator.NotBountyOwner.selector, bountyId, mallory)
        );
        coordinator.requestBatchJudging(bountyId, actualBundleHash);

        vm.prank(owner);
        vm.expectRevert(AdvancedJudgingCoordinator.InvalidBundleHash.selector);
        coordinator.requestBatchJudging(bountyId, keccak256(bytes("wrong bundle")));
    }

    function testBatchJudgingUsesAllSubmissionsTogether() public {
        _submitEncrypted(alice, "alice-answer", "ipfs://encrypted/alice", "ciphertext-alice");
        _submitEncrypted(bob, "bob-answer", "ipfs://encrypted/bob", "ciphertext-bob");
        vm.warp(SUBMISSION_DEADLINE);

        bytes32 bundleHash = registry.computeEncryptedBundleHash(bountyId);
        bytes32 expectedJobId = keccak256(
            abi.encodePacked(address(tee), address(coordinator), bountyId, bundleHash, uint256(2))
        );

        vm.expectEmit(true, true, false, true);
        emit AdvancedJudgingCoordinator.BatchJudgingRequested(bountyId, expectedJobId, bundleHash, 2);

        vm.prank(owner);
        bytes32 jobId = coordinator.requestBatchJudging(bountyId, bundleHash);

        assertEq(jobId, expectedJobId);
        assertEq(tee.lastSubmissionCount(), 2);
        assertEq(tee.lastEncryptedBundleHash(), bundleHash);
        assertEq(tee.lastRequester(), address(coordinator));

        (, , , , EncryptedSubmissionRegistry.SubmissionStatus aliceStatus) =
            registry.getSubmission(bountyId, 0);
        (, , , , EncryptedSubmissionRegistry.SubmissionStatus bobStatus) =
            registry.getSubmission(bountyId, 1);
        assertEq(uint256(aliceStatus), uint256(EncryptedSubmissionRegistry.SubmissionStatus.JudgingRequested));
        assertEq(uint256(bobStatus), uint256(EncryptedSubmissionRegistry.SubmissionStatus.JudgingRequested));
    }

    function testUnauthorizedResultAndInvalidRevealBundleRejected() public {
        bytes32 jobId = _requestTwoSubmissionBatch();

        vm.prank(mallory);
        vm.expectRevert(
            abi.encodeWithSelector(AdvancedJudgingCoordinator.NotRitualJudgeAdapter.selector, mallory)
        );
        coordinator.receiveRitualJudgingResult(
            bountyId,
            keccak256(bytes("revealed")),
            "ipfs://revealed-bundle",
            keccak256(bytes("ranking")),
            "ipfs://ranking",
            keccak256(bytes("summary")),
            "ipfs://summary",
            1
        );

        vm.expectRevert(AdvancedJudgingCoordinator.EmptyHash.selector);
        tee.submitMockResult(
            coordinator,
            jobId,
            bytes32(0),
            "ipfs://revealed-bundle",
            keccak256(bytes("ranking")),
            "ipfs://ranking",
            keccak256(bytes("summary")),
            "ipfs://summary",
            1
        );
    }

    // ---------------------------------------------------------------------
    // Result callback, human finalization, and compatibility
    // ---------------------------------------------------------------------

    function testOwnerFinalizationAfterMockRitualAdapterResult() public {
        bytes32 jobId = _requestTwoSubmissionBatch();

        bytes32 revealedHash = keccak256(bytes("revealed answers bundle"));
        bytes32 rankingHash = keccak256(bytes("ranking json"));
        bytes32 summaryHash = keccak256(bytes("summary text"));

        tee.submitMockResult(
            coordinator,
            jobId,
            revealedHash,
            "ipfs://revealed-bundle",
            rankingHash,
            "ipfs://ranking",
            summaryHash,
            "ipfs://summary",
            1
        );

        uint256 bobBefore = bob.balance;

        vm.expectEmit(true, true, true, true);
        emit AdvancedJudgingCoordinator.AdvancedWinnerFinalized(bountyId, 1, bob, REWARD);

        vm.prank(owner);
        coordinator.finalizeWinner(bountyId);

        assertEq(bob.balance, bobBefore + REWARD);

        (, , , uint256 reward, , , bool judgingComplete, bool finalized, ) =
            coordinator.getAdvancedBountyCore(bountyId);

        (
            , , bytes32 storedRevealHash,
            string memory revealRef,
            bytes32 storedRankingHash,
            string memory rankingRef,
            bytes32 storedSummaryHash,
            string memory summaryRef,
            uint256 winnerIndex,
            address winner
        ) = coordinator.getAdvancedJudgingResult(bountyId);

        assertEq(reward, 0);
        assertTrue(judgingComplete);
        assertTrue(finalized);
        assertEq(storedRevealHash, revealedHash);
        assertEq(revealRef, "ipfs://revealed-bundle");
        assertEq(storedRankingHash, rankingHash);
        assertEq(rankingRef, "ipfs://ranking");
        assertEq(storedSummaryHash, summaryHash);
        assertEq(summaryRef, "ipfs://summary");
        assertEq(winnerIndex, 1);
        assertEq(winner, bob);
    }

    function testWinnerCannotBeFinalizedBeforeAdapterResult() public {
        _requestTwoSubmissionBatch();
        vm.prank(owner);
        vm.expectRevert(AdvancedJudgingCoordinator.JudgingNotComplete.selector);
        coordinator.finalizeWinner(bountyId);
    }

    function testCommitRevealCompatibilityStillWorks() public {
        vm.prank(owner);
        uint256 requiredBountyId = requiredJudge.createBounty{value: REWARD}(
            "Required bounty",
            "Commit reveal still works",
            SUBMISSION_DEADLINE,
            SUBMISSION_DEADLINE + 1 days
        );

        bytes32 salt = _salt("required-alice");
        bytes32 commitment = keccak256(abi.encodePacked("required answer", salt, alice, requiredBountyId));

        vm.prank(alice);
        requiredJudge.submitCommitment(requiredBountyId, commitment);

        vm.warp(SUBMISSION_DEADLINE);
        vm.prank(alice);
        requiredJudge.revealAnswer(requiredBountyId, "required answer", salt);

        (, , bool revealed, string memory answer) = requiredJudge.getSubmission(requiredBountyId, 0);
        assertTrue(revealed);
        assertEq(answer, "required answer");
    }

    function _requestTwoSubmissionBatch() private returns (bytes32 jobId) {
        _submitEncrypted(alice, "alice-answer", "ipfs://encrypted/alice", "ciphertext-alice");
        _submitEncrypted(bob, "bob-answer", "ipfs://encrypted/bob", "ciphertext-bob");
        vm.warp(SUBMISSION_DEADLINE);
        bytes32 bundleHash = registry.computeEncryptedBundleHash(bountyId);
        vm.prank(owner);
        jobId = coordinator.requestBatchJudging(bountyId, bundleHash);
    }

    // ---------------------------------------------------------------------
    // Helpers
    // ---------------------------------------------------------------------

    function _submitEncrypted(
        address participant,
        string memory answer,
        string memory encryptedReference,
        string memory ciphertext
    ) private {
        vm.prank(participant);
        coordinator.submitEncryptedReference(
            bountyId,
            _commitment(answer, _salt(_label(participant)), participant),
            encryptedReference,
            keccak256(bytes(ciphertext))
        );
    }

    function _commitment(
        string memory answer,
        bytes32 salt,
        address participant
    ) private view returns (bytes32) {
        return keccak256(abi.encodePacked(answer, salt, participant, bountyId));
    }

    function _salt(string memory label) private pure returns (bytes32) {
        return keccak256(abi.encodePacked(label));
    }

    function _label(address participant) private view returns (string memory) {
        if (participant == alice) return "alice";
        if (participant == bob) return "bob";
        return "participant";
    }
}
