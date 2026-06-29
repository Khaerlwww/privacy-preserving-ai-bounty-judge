"use client";

import { useMemo, useState } from "react";
import { useAccount } from "wagmi";
import { bytesToHex, encodePacked, isHex, keccak256, type Hex } from "viem";
import { useNow } from "@/hooks/useNow";
import aiJudgeAbi from "@/abi/AIJudge";
import { contractAddress } from "@/config/contract";
import { ritualChain } from "@/config/wagmi";
import { canCommit, canReveal, type Bounty } from "@/lib/bounty";
import { useWriteTx } from "@/hooks/useWriteTx";
import {
  Card,
  CardHeader,
  CardBody,
  Field,
  Input,
  Textarea,
  Button,
  TxStatus,
  Notice,
} from "@/components/ui";

const explorerBase = ritualChain.blockExplorers?.default.url;

function randomSalt(): Hex {
  const bytes = new Uint8Array(32);
  crypto.getRandomValues(bytes);
  return bytesToHex(bytes);
}

function isBytes32(value: string): value is Hex {
  return isHex(value) && value.length === 66;
}

export function SubmitAnswer({
  bountyId,
  bounty,
  onSubmitted,
}: {
  bountyId: bigint;
  bounty: Bounty;
  onSubmitted: () => void;
}) {
  const { address, isConnected } = useAccount();
  const [answer, setAnswer] = useState("");
  const [salt, setSalt] = useState<Hex>(() => randomSalt());
  const now = useNow();
  const tx = useWriteTx(() => onSubmitted());

  const nowSeconds = now / 1000;
  const commitOpen = canCommit(bounty, nowSeconds);
  const revealOpen = canReveal(bounty, nowSeconds);

  const commitment = useMemo(() => {
    if (!address || !answer.trim() || !isBytes32(salt)) return null;
    return keccak256(
      encodePacked(
        ["string", "bytes32", "address", "uint256"],
        [answer.trim(), salt, address, bountyId],
      ),
    );
  }, [address, answer, salt, bountyId]);

  if (!commitOpen && !revealOpen) return null;

  async function handleCommit(e: React.FormEvent) {
    e.preventDefault();
    if (!commitment || !contractAddress) return;
    try {
      await tx.run({
        address: contractAddress,
        abi: aiJudgeAbi,
        functionName: "submitCommitment",
        args: [bountyId, commitment],
        chainId: ritualChain.id,
      });
    } catch {
      /* surfaced via tx.state */
    }
  }

  async function handleReveal(e: React.FormEvent) {
    e.preventDefault();
    if (!answer.trim() || !isBytes32(salt) || !contractAddress) return;
    try {
      await tx.run({
        address: contractAddress,
        abi: aiJudgeAbi,
        functionName: "revealAnswer",
        args: [bountyId, answer.trim(), salt],
        chainId: ritualChain.id,
      });
    } catch {
      /* surfaced via tx.state */
    }
  }

  return (
    <Card>
      <CardHeader
        title={commitOpen ? "Submit commitment" : "Reveal answer"}
        subtitle={
          commitOpen
            ? "Only the hash is sent on-chain. Save your answer and salt for reveal."
            : "Reveal the exact answer and salt used to create your commitment."
        }
      />
      <CardBody>
        <form onSubmit={commitOpen ? handleCommit : handleReveal} className="space-y-3">
          <Field label="Your answer">
            <Textarea
              value={answer}
              onChange={(e) => setAnswer(e.target.value)}
              rows={5}
              placeholder="Write your submission…"
            />
          </Field>

          <Field label="Salt" hint="Keep this private until reveal. Must be bytes32 hex.">
            <div className="flex gap-2">
              <Input value={salt} onChange={(e) => setSalt(e.target.value as Hex)} />
              <Button type="button" onClick={() => setSalt(randomSalt())} disabled={tx.isBusy}>
                New
              </Button>
            </div>
          </Field>

          {commitOpen && commitment ? (
            <Notice tone="indigo">
              Commitment preview: <span className="font-mono break-all">{commitment}</span>
            </Notice>
          ) : null}

          <Button
            type="submit"
            disabled={!isConnected || !answer.trim() || !isBytes32(salt) || tx.isBusy}
            className="w-full"
          >
            {tx.isBusy ? "Submitting…" : commitOpen ? "Submit commitment" : "Reveal answer"}
          </Button>

          {!isConnected && <p className="text-xs text-zinc-500">Connect your wallet first.</p>}

          <TxStatus state={tx.state} error={tx.error} hash={tx.hash} explorerBase={explorerBase} />
        </form>
      </CardBody>
    </Card>
  );
}
