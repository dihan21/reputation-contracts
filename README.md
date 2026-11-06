# Validator Reputation Contracts for Hyperledger Besu

A Solidity contract and TypeScript scripts for recording validator activity statistics used by a reputation-based QBFT research implementation.

This repository provides the on-chain statistics component of my research on reputation-based validator selection. The modified Besu client reads these statistics to calculate reputation scores and select validator committees.

**Researcher:** Kazi Noor e Saba  
**Status:** Experimental research implementation.

## Related implementation

The consensus-side implementation is maintained in:

[Modified Hyperledger Besu — backup-before-adaptive-model branch](https://github.com/nooresaba26/besu/tree/backup-before-adaptive-model)

The responsibilities are divided as follows:

- **This repository:** validator registration, on-chain activity counters, deployment, account funding, and inspection scripts.
- **Modified Besu client:** performance observation, reputation calculation, time decay, participation balancing, committee selection, and reputation-update transaction submission.

The contract stores inputs to the reputation model. It does not calculate the final weighted reputation score.

## Contract functionality

`ReputationManager.sol` supports:

- Owner-controlled validator registration and deactivation.
- Retrieval of the active validator list.
- Submission of activity reports by registered active validators.
- Storage and retrieval of validator statistics.
- Events for registration, deactivation, observation, online activity, selection, and voting outcomes.

The account that deploys the contract becomes its owner.

## Stored statistics

| Field | Meaning in the current implementation |
|---|---|
| `observedBlocks` | Number of accepted reporting calls during which the validator was active. |
| `onlineBlocks` | Number of recorded appearances in the online-validator list. |
| `participatedRounds` | Counter incremented when the validator appears in the selected-validator list. |
| `successfulVotes` | Number of recorded appearances in the successful-voter list. |
| `unsuccessfulVotes` | Number of recorded appearances in the unsuccessful-voter list. |
| `selectedRounds` | Counter incremented when the validator appears in the selected-validator list. |
| `consecutiveParticipation` | Participation streak calculated from the supplied block numbers. |
| `lastParticipatedBlock` | Most recent supplied block number for which the validator was selected. |
| `active` | Whether the validator is currently active in the registry. |

`participatedRounds` and `selectedRounds` are incremented together in the current contract. They do not independently count QBFT retry rounds.

## Repository contents

| File | Purpose |
|---|---|
| [`contracts/ReputationManager.sol`](contracts/ReputationManager.sol) | Validator registry and statistics storage. |
| [`scripts/deploy.ts`](scripts/deploy.ts) | Deploys the contract. |
| [`scripts/register-all.ts`](scripts/register-all.ts) | Registers the configured validator addresses. |
| [`scripts/fund-validators.ts`](scripts/fund-validators.ts) | Funds configured validator accounts on the development network. |
| [`scripts/read-stats.ts`](scripts/read-stats.ts) | Prints stored validator statistics. |
| [`scripts/test-reputation.ts`](scripts/test-reputation.ts) | Performs a manual single-validator registration check. |
| [`hardhat.config.ts`](hardhat.config.ts) | Solidity compiler and local Besu network configuration. |

## Technology

- Solidity 0.8.20 compiler configuration
- Hardhat 3
- TypeScript
- ethers.js 6
- Hyperledger Besu
- Solidity EVM target: `paris`

## Configuration and experiment workflow

The scripts currently connect to `http://127.0.0.1:854
