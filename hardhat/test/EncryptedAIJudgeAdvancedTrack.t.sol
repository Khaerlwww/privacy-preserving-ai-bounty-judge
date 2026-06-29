// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {EncryptedAIJudge} from "../contracts/EncryptedAIJudge.sol";
import {IRitualJudgeAdapter} from "../contracts/interfaces/IRitualJudgeAdapter.sol";

contract MockRitualJudgeAdapter is IRitualJudgeAdapter {
    bytes32 public lastJobId;
    uint256 public lastBountyId;
    bytes32 public lastEncryptedBundleHash;
    uint256 public lastSubmissionCount;

    function requestBatchJudging(
        uint256 bountyId,
        bytes32 encryptedBundleHash,
        uint256 submissionCount
    ) external returns (bytes32 jobId) {
        jobId = keccak256(abi.encodePacked(msg.sender, bountyId, encryptedBundleHash, submissionCount));
        lastJobId = jobId;
        lastBountyId = bountyId;
        lastEncryptedBundleHash = encryptedBundleHash;
        lastSubmissionCount = submissionCount;
    }

    function submitResult(
        EncryptedAIJudge judge,
        uint256 bountyId,
        bytes32 resultHash,
        string calldata resultURI,
        uint256 winnerIndex
    ) external {
        judge.submitJudgingResult(bountyId, resultHash, resultURI, winnerIndex);
    }
}

contract EncryptedAIJudgeAdvancedTrackTest is Test {
    EncryptedAIJudge private judge;
    MockRitualJudgeAdapter private adapter;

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
        adapter = new MockRitualJudgeAdapter();
        judge = new EncryptedAIJudge(IRitualJudgeAdapter(address(adapter)));

        vm.deal(owner, 100 ether);
        vm.deal(alice, 10 ether);
        vm.deal(bob, 10 ether);

        vm.prank(owner);
        bountyId = judge.createEncryptedBounty{value: REWARD}(
            "Hidden bounty",
            "Best encrypted answer wins",
            SUBMISSION_DEADLINE
        );
    }

    function testEncryptedSubmissionAccepted() public {
        bytes32 commitment = _commitment("answer one", _salt("alice"), alice);
        bytes32 ciphertextHash = keccak256(bytes("ciphertext:alice"));

        vm.expectEmit(true, true, true, true);
        emit EncryptedAIJudge.EncryptedSubmissionAccepted(
            bountyId,
            0,
            alice,
            commitment,
            "ipfs://encrypted-alice",
            ciphertextHash
        );

        vm.prank(alice);
        judge.submitEncryptedAnswer(
            bountyId,
            commitment,
            "ipfs://encrypted-alice",
            ciphertextHash
        );

        (
            address participant,
            bytes32 storedCommitment,
            string memory encryptedURI,
            bytes32 storedCiphertextHash
        ) = judge.getEncryptedSubmission(bountyId, 0);

        assertEq(participant, alice);
        assertEq(storedCommitment, commitment);
        assertEq(encryptedURI, "ipfs://encrypted-alice");
        assertEq(storedCiphertextHash, ciphertextHash);
    }

    function testPlaintextNeverStoredOnChain() public {
        string memory plaintext = "secret answer that must not be stored";
        _submitEncrypted(alice, plaintext, "ipfs://encrypted-alice", "ciphertext:alice");

        (, , string memory encryptedURI, bytes32 ciphertextHash) = judge.getEncryptedSubmission(bountyId, 0);

        assertEq(encryptedURI, "ipfs://encrypted-alice");
        assertEq(ciphertextHash, keccak256(bytes("ciphertext:alice")));
        assertNotEq(keccak256(bytes(encryptedURI)), keccak256(bytes(plaintext)));
    }

    function testInvalidEncryptedPayloadRejected() public {
        bytes32 commitment = _commitment("answer one", _salt("alice"), alice);

        vm.startPrank(alice);
        vm.expectRevert(EncryptedAIJudge.EmptyEncryptedAnswerURI.selector);
        judge.submitEncryptedAnswer(
            bountyId,
            commitment,
            "",
            keccak256(bytes("ciphertext"))
        );

        vm.expectRevert(EncryptedAIJudge.EmptyEncryptedAnswerHash.selector);
        judge.submitEncryptedAnswer(
            bountyId,
            commitment,
            "ipfs://encrypted-alice",
            bytes32(0)
        );
        vm.stopPrank();
    }

    function testDuplicateParticipantAndCiphertextRejected() public {
        _submitEncrypted(alice, "answer one", "ipfs://encrypted-alice", "ciphertext:alice");

        vm.prank(alice);
        vm.expectRevert(EncryptedAIJudge.DuplicateCommitment.selector);
        judge.submitEncryptedAnswer(
            bountyId,
            _commitment("answer two", _salt("alice-2"), alice),
            "ipfs://encrypted-alice-2",
            keccak256(bytes("ciphertext:alice-2"))
        );

        vm.prank(bob);
        vm.expectRevert(EncryptedAIJudge.EncryptedAnswerHashAlreadyUsed.selector);
        judge.submitEncryptedAnswer(
            bountyId,
            _commitment("answer bob", _salt("bob"), bob),
            "ipfs://encrypted-bob",
            keccak256(bytes("ciphertext:alice"))
        );
    }

    function testJudgingCannotHappenBeforeDeadline() public {
        _submitEncrypted(alice, "answer one", "ipfs://encrypted-alice", "ciphertext:alice");

        vm.prank(owner);
        vm.expectRevert(EncryptedAIJudge.JudgingTooEarly.selector);
        judge.requestRitualJudging(bountyId, _bundleHash());
    }

    function testJudgingResultCannotBeSubmittedByUnauthorizedCaller() public {
        _submitEncrypted(alice, "answer one", "ipfs://encrypted-alice", "ciphertext:alice");
        vm.warp(SUBMISSION_DEADLINE);

        vm.prank(owner);
        judge.requestRitualJudging(bountyId, _bundleHash());

        vm.prank(mallory);
        vm.expectRevert(
            abi.encodeWithSelector(EncryptedAIJudge.NotRitualJudgeAdapter.selector, mallory)
        );
        judge.submitJudgingResult(
            bountyId,
            keccak256(bytes("result")),
            "ipfs://tee-result",
            0
        );
    }

    function testBatchJudgingRequestUsesMockAdapter() public {
        _submitEncrypted(alice, "answer one", "ipfs://encrypted-alice", "ciphertext:alice");
        _submitEncrypted(bob, "answer two", "ipfs://encrypted-bob", "ciphertext:bob");
        vm.warp(SUBMISSION_DEADLINE);

        bytes32 bundleHash = _bundleHash();
        bytes32 expectedJobId = keccak256(abi.encodePacked(address(judge), bountyId, bundleHash, uint256(2)));

        vm.expectEmit(true, true, false, true);
        emit EncryptedAIJudge.RitualJudgingRequested(bountyId, expectedJobId, bundleHash, 2);

        vm.prank(owner);
        bytes32 jobId = judge.requestRitualJudging(bountyId, bundleHash);

        assertEq(jobId, expectedJobId);
        assertEq(adapter.lastBountyId(), bountyId);
        assertEq(adapter.lastEncryptedBundleHash(), bundleHash);
        assertEq(adapter.lastSubmissionCount(), 2);

        (, , , , , bool judgingRequested, bool judgingComplete, , bytes32 storedBundleHash, bytes32 ritualJobId, , , , uint256 count) =
            judge.getEncryptedBounty(bountyId);
        assertTrue(judgingRequested);
        assertFalse(judgingComplete);
        assertEq(storedBundleHash, bundleHash);
        assertEq(ritualJobId, expectedJobId);
        assertEq(count, 2);
    }

    function testWinnerCannotBeFinalizedBeforeJudging() public {
        _submitEncrypted(alice, "answer one", "ipfs://encrypted-alice", "ciphertext:alice");
        vm.warp(SUBMISSION_DEADLINE);

        vm.prank(owner);
        judge.requestRitualJudging(bountyId, _bundleHash());

        vm.prank(owner);
        vm.expectRevert(EncryptedAIJudge.JudgingNotComplete.selector);
        judge.finalizeWinner(bountyId);
    }

    function testWinnerFinalizationSucceedsAfterValidResult() public {
        _submitEncrypted(alice, "answer one", "ipfs://encrypted-alice", "ciphertext:alice");
        _submitEncrypted(bob, "answer two", "ipfs://encrypted-bob", "ciphertext:bob");
        vm.warp(SUBMISSION_DEADLINE);

        vm.prank(owner);
        judge.requestRitualJudging(bountyId, _bundleHash());

        bytes32 resultHash = keccak256(bytes("ranked-result-bob-wins"));
        adapter.submitResult(judge, bountyId, resultHash, "ipfs://tee-result", 1);

        uint256 bobBefore = bob.balance;

        vm.expectEmit(true, true, true, true);
        emit EncryptedAIJudge.EncryptedWinnerFinalized(bountyId, 1, bob, REWARD);

        vm.prank(owner);
        judge.finalizeWinner(bountyId);

        assertEq(bob.balance, bobBefore + REWARD);

        (, , , uint256 reward, , , bool judgingComplete, bool finalized, , , bytes32 storedResultHash, string memory resultURI, uint256 winnerIndex, ) =
            judge.getEncryptedBounty(bountyId);
        assertEq(reward, 0);
        assertTrue(judgingComplete);
        assertTrue(finalized);
        assertEq(storedResultHash, resultHash);
        assertEq(resultURI, "ipfs://tee-result");
        assertEq(winnerIndex, 1);
    }

    function testInvalidWinnerResultRejectedByAdapterCallback() public {
        _submitEncrypted(alice, "answer one", "ipfs://encrypted-alice", "ciphertext:alice");
        vm.warp(SUBMISSION_DEADLINE);

        vm.prank(owner);
        judge.requestRitualJudging(bountyId, _bundleHash());

        vm.expectRevert(EncryptedAIJudge.InvalidWinnerIndex.selector);
        adapter.submitResult(
            judge,
            bountyId,
            keccak256(bytes("bad-result")),
            "ipfs://tee-result",
            1
        );
    }

    function _submitEncrypted(
        address participant,
        string memory answer,
        string memory encryptedURI,
        string memory ciphertext
    ) private {
        vm.prank(participant);
        judge.submitEncryptedAnswer(
            bountyId,
            _commitment(answer, _salt(_label(participant)), participant),
            encryptedURI,
            keccak256(bytes(ciphertext))
        );
    }

    function _commitment(
        string memory answer,
        bytes32 salt,
        address submitter
    ) private view returns (bytes32) {
        return keccak256(abi.encodePacked(answer, salt, submitter, bountyId));
    }

    function _salt(string memory label) private pure returns (bytes32) {
        return keccak256(abi.encodePacked(label));
    }

    function _label(address participant) private view returns (string memory) {
        if (participant == alice) return "alice";
        if (participant == bob) return "bob";
        return "participant";
    }

    function _bundleHash() private pure returns (bytes32) {
        return keccak256(bytes("ordered encrypted bundle v1"));
    }
}
