// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {AIJudge} from "../contracts/AIJudge.sol";

contract RejectEth {
    function submitCommitment(AIJudge judge, uint256 bountyId, bytes32 commitment) external {
        judge.submitCommitment(bountyId, commitment);
    }

    function revealAnswer(
        AIJudge judge,
        uint256 bountyId,
        string calldata answer,
        bytes32 salt
    ) external {
        judge.revealAnswer(bountyId, answer, salt);
    }

    receive() external payable {
        revert("reject eth");
    }
}

contract AIJudgeCommitRevealTest is Test {
    AIJudge private judge;

    address private owner = address(0xA11CE);
    address private alice = address(0xB0B);
    address private bob = address(0xCAFE);

    uint256 private constant START = 1_700_000_000;
    uint256 private constant SUBMISSION_DEADLINE = START + 1 days;
    uint256 private constant REVEAL_DEADLINE = START + 2 days;
    uint256 private constant REWARD = 1 ether;

    uint256 private bountyId;

    function setUp() public {
        vm.warp(START);
        judge = new AIJudge();
        vm.deal(owner, 100 ether);
        vm.deal(alice, 10 ether);
        vm.deal(bob, 10 ether);

        vm.prank(owner);
        bountyId = judge.createBounty{value: REWARD}(
            "Privacy bounty",
            "Best secure design wins",
            SUBMISSION_DEADLINE,
            REVEAL_DEADLINE
        );
    }

    // ---------------------------------------------------------------------
    // Submission phase
    // ---------------------------------------------------------------------

    function testSuccessfulCommitment() public {
        bytes32 commitment = _commitment("answer one", _salt("alice"), alice);

        vm.expectEmit(true, true, true, true);
        emit AIJudge.CommitmentSubmitted(bountyId, 0, alice, commitment);

        vm.prank(alice);
        judge.submitCommitment(bountyId, commitment);

        (address submitter, bytes32 storedCommitment, bool revealed, string memory answer) =
            judge.getSubmission(bountyId, 0);

        assertEq(submitter, alice);
        assertEq(storedCommitment, commitment);
        assertFalse(revealed);
        assertEq(answer, "");
    }

    function testDuplicateCommitmentReverts() public {
        vm.startPrank(alice);
        judge.submitCommitment(bountyId, _commitment("answer one", _salt("alice"), alice));

        vm.expectRevert(AIJudge.DuplicateCommitment.selector);
        judge.submitCommitment(bountyId, _commitment("answer two", _salt("alice-2"), alice));
        vm.stopPrank();
    }

    function testSubmitAfterDeadlineReverts() public {
        vm.warp(SUBMISSION_DEADLINE);

        vm.prank(alice);
        vm.expectRevert(AIJudge.SubmissionClosed.selector);
        judge.submitCommitment(bountyId, _commitment("late", _salt("late"), alice));
    }

    function testEmptyCommitmentReverts() public {
        vm.prank(alice);
        vm.expectRevert(AIJudge.EmptyCommitment.selector);
        judge.submitCommitment(bountyId, bytes32(0));
    }

    function testCopiedCommitmentReverts() public {
        bytes32 commitment = _commitment("answer one", _salt("alice"), alice);

        vm.prank(alice);
        judge.submitCommitment(bountyId, commitment);

        vm.prank(bob);
        vm.expectRevert(AIJudge.CommitmentAlreadyUsed.selector);
        judge.submitCommitment(bountyId, commitment);
    }

    // ---------------------------------------------------------------------
    // Reveal phase
    // ---------------------------------------------------------------------

    function testNoCommitmentRevealReverts() public {
        vm.warp(SUBMISSION_DEADLINE);

        vm.prank(alice);
        vm.expectRevert(AIJudge.NoCommitment.selector);
        judge.revealAnswer(bountyId, "answer one", _salt("alice"));
    }

    function testTooLongAnswerRevealReverts() public {
        string memory longAnswer = _longAnswer(2_001);
        bytes32 salt = _salt("long");
        _commitAs(alice, longAnswer, salt);
        vm.warp(SUBMISSION_DEADLINE);

        vm.prank(alice);
        vm.expectRevert(AIJudge.AnswerTooLong.selector);
        judge.revealAnswer(bountyId, longAnswer, salt);
    }

    function testJudgeWithNoRevealedSubmissionsReverts() public {
        _commitAs(alice, "answer one", _salt("alice"));
        vm.warp(REVEAL_DEADLINE);

        vm.prank(owner);
        vm.expectRevert(AIJudge.NoRevealedSubmissions.selector);
        judge.judgeAll(bountyId, bytes("batch review"));
    }

    function testRevealSuccess() public {
        _commitAs(alice, "answer one", _salt("alice"));
        vm.warp(SUBMISSION_DEADLINE);

        vm.expectEmit(true, true, true, true);
        emit AIJudge.AnswerRevealed(
            bountyId,
            0,
            alice,
            _commitment("answer one", _salt("alice"), alice)
        );

        vm.prank(alice);
        judge.revealAnswer(bountyId, "answer one", _salt("alice"));

        (, , bool revealed, string memory answer) = judge.getSubmission(bountyId, 0);
        assertTrue(revealed);
        assertEq(answer, "answer one");
    }

    function testInvalidSaltReverts() public {
        _commitAs(alice, "answer one", _salt("alice"));
        vm.warp(SUBMISSION_DEADLINE);

        vm.prank(alice);
        vm.expectRevert(AIJudge.InvalidReveal.selector);
        judge.revealAnswer(bountyId, "answer one", _salt("wrong"));
    }

    function testInvalidAnswerReverts() public {
        _commitAs(alice, "answer one", _salt("alice"));
        vm.warp(SUBMISSION_DEADLINE);

        vm.prank(alice);
        vm.expectRevert(AIJudge.InvalidReveal.selector);
        judge.revealAnswer(bountyId, "copied improved answer", _salt("alice"));
    }

    function testRevealBeforeRevealPhaseReverts() public {
        _commitAs(alice, "answer one", _salt("alice"));

        vm.prank(alice);
        vm.expectRevert(AIJudge.RevealNotStarted.selector);
        judge.revealAnswer(bountyId, "answer one", _salt("alice"));
    }

    function testRevealAfterDeadlineReverts() public {
        _commitAs(alice, "answer one", _salt("alice"));
        vm.warp(REVEAL_DEADLINE);

        vm.prank(alice);
        vm.expectRevert(AIJudge.RevealClosed.selector);
        judge.revealAnswer(bountyId, "answer one", _salt("alice"));
    }

    function testDoubleRevealReverts() public {
        _commitAs(alice, "answer one", _salt("alice"));
        vm.warp(SUBMISSION_DEADLINE);

        vm.startPrank(alice);
        judge.revealAnswer(bountyId, "answer one", _salt("alice"));

        vm.expectRevert(AIJudge.AlreadyRevealed.selector);
        judge.revealAnswer(bountyId, "answer one", _salt("alice"));
        vm.stopPrank();
    }

    // ---------------------------------------------------------------------
    // Batch judging
    // ---------------------------------------------------------------------

    function testJudgeBeforeRevealCompleteReverts() public {
        _commitAs(alice, "answer one", _salt("alice"));
        vm.warp(SUBMISSION_DEADLINE);

        vm.prank(alice);
        judge.revealAnswer(bountyId, "answer one", _salt("alice"));

        vm.prank(owner);
        vm.expectRevert(AIJudge.RevealPhaseNotComplete.selector);
        judge.judgeAll(bountyId, bytes("batch review"));
    }

    function testUnauthorizedJudgingReverts() public {
        _commitAndRevealAlice();
        vm.warp(REVEAL_DEADLINE);

        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(AIJudge.NotBountyOwner.selector, bountyId, alice)
        );
        judge.judgeAll(bountyId, bytes("batch review"));
    }

    function testSuccessfulJudging() public {
        _commitAndRevealAlice();
        vm.warp(REVEAL_DEADLINE);

        bytes memory review = bytes('{"winnerIndex":0,"score":95}');

        vm.expectEmit(true, false, false, true);
        emit AIJudge.JudgingStarted(bountyId, 1, review);
        vm.expectEmit(true, false, false, true);
        emit AIJudge.JudgingCompleted(bountyId, review);

        vm.prank(owner);
        judge.judgeAll(bountyId, review);

        (, , , , , , bool judged, , , uint256 revealedCount, , bytes memory aiReview) =
            judge.getBounty(bountyId);

        assertTrue(judged);
        assertEq(revealedCount, 1);
        assertEq(aiReview, review);
    }

    function testDoubleJudgingReverts() public {
        _commitAndRevealAlice();
        vm.warp(REVEAL_DEADLINE);

        vm.startPrank(owner);
        judge.judgeAll(bountyId, bytes('{"winnerIndex":0}'));

        vm.expectRevert(AIJudge.AlreadyJudged.selector);
        judge.judgeAll(bountyId, bytes('{"winnerIndex":0}'));
        vm.stopPrank();
    }

    // ---------------------------------------------------------------------
    // Winner finalization and payout
    // ---------------------------------------------------------------------

    function testUnauthorizedFinalizationReverts() public {
        _commitAndRevealAlice();
        vm.warp(REVEAL_DEADLINE);

        vm.prank(owner);
        judge.judgeAll(bountyId, bytes('{"winnerIndex":0}'));

        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(AIJudge.NotBountyOwner.selector, bountyId, alice)
        );
        judge.finalizeWinner(bountyId, 0);
    }

    function testDoubleFinalizeReverts() public {
        _commitAndRevealAlice();
        vm.warp(REVEAL_DEADLINE);

        vm.startPrank(owner);
        judge.judgeAll(bountyId, bytes('{"winnerIndex":0}'));
        judge.finalizeWinner(bountyId, 0);

        vm.expectRevert(AIJudge.AlreadyFinalized.selector);
        judge.finalizeWinner(bountyId, 0);
        vm.stopPrank();
    }

    function testFinalizePaymentFailureReverts() public {
        RejectEth rejectWinner = new RejectEth();
        string memory answer = "contract answer";
        bytes32 salt = _salt("reject");
        bytes32 commitment = keccak256(abi.encodePacked(answer, salt, address(rejectWinner), bountyId));

        rejectWinner.submitCommitment(judge, bountyId, commitment);
        vm.warp(SUBMISSION_DEADLINE);
        rejectWinner.revealAnswer(judge, bountyId, answer, salt);
        vm.warp(REVEAL_DEADLINE);

        vm.startPrank(owner);
        judge.judgeAll(bountyId, bytes('{"winnerIndex":0}'));

        vm.expectRevert(AIJudge.PaymentFailed.selector);
        judge.finalizeWinner(bountyId, 0);
        vm.stopPrank();
    }

    function testFinalizeBeforeJudgingReverts() public {
        _commitAndRevealAlice();
        vm.warp(REVEAL_DEADLINE);

        vm.prank(owner);
        vm.expectRevert(AIJudge.JudgingNotComplete.selector);
        judge.finalizeWinner(bountyId, 0);
    }

    function testFinalizeSuccess() public {
        _commitAndRevealAlice();
        vm.warp(REVEAL_DEADLINE);

        vm.prank(owner);
        judge.judgeAll(bountyId, bytes('{"winnerIndex":0}'));

        uint256 aliceBefore = alice.balance;

        vm.expectEmit(true, true, true, true);
        emit AIJudge.WinnerSelected(bountyId, 0, alice);
        vm.expectEmit(true, true, true, true);
        emit AIJudge.WinnerFinalized(bountyId, 0, alice, REWARD);

        vm.prank(owner);
        judge.finalizeWinner(bountyId, 0);

        assertEq(alice.balance, aliceBefore + REWARD);

        (, , , uint256 reward, , , , bool finalized, , , uint256 winnerIndex, ) =
            judge.getBounty(bountyId);
        assertEq(reward, 0);
        assertTrue(finalized);
        assertEq(winnerIndex, 0);
    }

    function testInvalidWinnerIndexReverts() public {
        _commitAndRevealAlice();
        vm.warp(REVEAL_DEADLINE);

        vm.prank(owner);
        judge.judgeAll(bountyId, bytes('{"winnerIndex":1}'));

        vm.prank(owner);
        vm.expectRevert(AIJudge.InvalidWinnerIndex.selector);
        judge.finalizeWinner(bountyId, 1);
    }

    function testUnrevealedWinnerIndexReverts() public {
        _commitAs(alice, "answer one", _salt("alice"));
        _commitAs(bob, "answer two", _salt("bob"));
        vm.warp(SUBMISSION_DEADLINE);

        vm.prank(alice);
        judge.revealAnswer(bountyId, "answer one", _salt("alice"));

        vm.warp(REVEAL_DEADLINE);
        vm.prank(owner);
        judge.judgeAll(bountyId, bytes('{"winnerIndex":1}'));

        vm.prank(owner);
        vm.expectRevert(AIJudge.WinnerNotRevealed.selector);
        judge.finalizeWinner(bountyId, 1);
    }

    // ---------------------------------------------------------------------
    // Helpers
    // ---------------------------------------------------------------------

    function _commitAndRevealAlice() private {
        _commitAs(alice, "answer one", _salt("alice"));
        vm.warp(SUBMISSION_DEADLINE);
        vm.prank(alice);
        judge.revealAnswer(bountyId, "answer one", _salt("alice"));
    }

    function _commitAs(address participant, string memory answer, bytes32 salt) private {
        vm.prank(participant);
        judge.submitCommitment(bountyId, _commitment(answer, salt, participant));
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

    function _longAnswer(uint256 length) private pure returns (string memory) {
        bytes memory out = new bytes(length);
        for (uint256 i = 0; i < length; i++) {
            out[i] = "a";
        }
        return string(out);
    }
}
