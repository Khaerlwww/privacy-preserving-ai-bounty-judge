"use client";

import { useState } from "react";
import { usePublicClient } from "wagmi";
import aiJudgeAbi from "@/abi/AIJudge";
import { contractAddress, executorAddress } from "@/config/contract";
import { ritualChain } from "@/config/wagmi";
import type { Bounty } from "@/lib/bounty";
import { buildJudgeAllLlmInput, type JudgeSubmission } from "@/lib/ritualLlm";
import { useWriteTx } from "@/hooks/useWriteTx";
import { Card, CardHeader, CardBody, Button, TxStatus, Notice, Spinner } from "@/components/ui";

const explorerBase = ritualChain.blockExplorers?.default.url;

export function JudgeAll({
  bountyId,
  bounty,
  isOwner,
  onJudged,
}: {
  bountyId: bigint;
  bounty: Bounty;
  isOwner: boolean;
  onJudged: () => void;
}) {
  const publicClient = usePublicClient({ chainId: ritualChain.id });
  const [gathering, setGathering] = useState(false);
  const [gatherError, setGatherError] = useState<string | null>(null);
  const tx = useWriteTx(() => onJudged());

  const count = Number(bounty.submissionCount);
  const revealedCount = Number(bounty.revealedCount);

  if (!isOwner || bounty.judged || bounty.finalized || revealedCount === 0) {
    return null;
  }

  async function handleJudge() {
    if (!publicClient || !contractAddress) return;
    setGatherError(null);
    setGathering(true);
    try {
      const submissions: JudgeSubmission[] = [];
      for (let i = 0; i < count; i++) {
        const [submitter, , revealed, answer] = await publicClient.readContract({
          address: contractAddress,
          abi: aiJudgeAbi,
          functionName: "getSubmission",
          args: [bountyId, BigInt(i)],
        });
        if (revealed) submissions.push({ index: i, submitter, answer });
      }

      if (submissions.length === 0) {
        throw new Error("No revealed submissions are eligible for judging.");
      }

      const llmInput = buildJudgeAllLlmInput({
        executorAddress,
        title: bounty.title,
        rubric: bounty.rubric,
        submissions,
      });

      setGathering(false);

      await tx.run({
        address: contractAddress,
        abi: aiJudgeAbi,
        functionName: "judgeAll",
        args: [bountyId, llmInput],
        chainId: ritualChain.id,
      });
    } catch (e) {
      setGathering(false);
      setGatherError(
        (e as { shortMessage?: string; message?: string }).shortMessage ||
          (e as Error).message ||
          "Failed to gather revealed submissions.",
      );
    }
  }

  const busy = gathering || tx.isBusy;

  return (
    <Card>
      <CardHeader
        title="Judge revealed answers"
        subtitle="Builds one batch AI request from valid revealed answers only."
      />
      <CardBody className="space-y-3">
        <Notice tone="indigo">
          AI review is advisory. The contract enforces eligibility; the bounty owner finalizes the payout.
        </Notice>

        <Button onClick={handleJudge} disabled={busy} className="w-full">
          {gathering ? (
            <>
              <Spinner /> Gathering {revealedCount} revealed answers…
            </>
          ) : tx.isBusy ? (
            "Judging…"
          ) : (
            `Judge revealed (${revealedCount})`
          )}
        </Button>
        {gatherError && <Notice tone="red">{gatherError}</Notice>}
        <TxStatus state={tx.state} error={tx.error} hash={tx.hash} explorerBase={explorerBase} />
      </CardBody>
    </Card>
  );
}
