# Hardhat Workspace

Solidity workspace for the Privacy-Preserving AI Bounty Judge assignment.

## Contracts

```text
contracts/
  AIJudge.sol                         Required Track commit-reveal bounty flow
  AdvancedJudgingCoordinator.sol      Advanced Track coordinator and reward escrow
  EncryptedSubmissionRegistry.sol     Advanced Track encrypted metadata registry
  MockRitualTEE.sol                   Local mock adapter for batch TEE judging
  interfaces/IRitualJudgeAdapter.sol  Adapter interface
```

## Commands

```bash
pnpm install
npx hardhat compile
forge build
forge test -vvv
npx hardhat test
```

## Local Chain

```bash
npx hardhat node --hostname 127.0.0.1 --port 8545
```

Required Track deployment module:

```bash
npx hardhat ignition deploy ignition/modules/AIJudge.ts --network localhost
```

The Advanced Track contracts are exercised by Foundry tests and can be deployed manually as:

1. `MockRitualTEE`
2. `AdvancedJudgingCoordinator(mockAdapter)`
3. read `coordinator.registry()` for the registry address
