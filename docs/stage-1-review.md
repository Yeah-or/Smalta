# Stage 1 review: SmaltaCore

An internal review, not an independent audit.

## Problems found in the first draft

| # | Problem | Fix |
| --- | --- | --- |
| 1 | If the block hash was unavailable, paid purchases were never revealed and the tokens could not be taken back. | `settle` refunds the purchase in full. After 1 day it does so without calling the randomness source, so a broken source cannot block the queue. |
| 2 | After a bot outage expired purchases were given a new block one at a time: 20 of them took 61 blocks to clear. | Expired purchases are refunded, and any number clears in one call. |
| 3 | An expired purchase was given a second random number, which contradicts "a purchase depends only on its own future block". | One purchase, one random number. |
| 4 | The fee was sent during `redeem`. A fee address that cannot receive the token would block every exit. | The fee is recorded and claimed separately with `claimFees`. |
| 5 | `waveSize` was unlimited. A huge wave could make revealing cost more gas than a block allows and freeze the queue. | At most 100 pictures per wave. |
| 6 | The pause limit of 180 days was only a convention, any number of days was accepted. | The constructor rejects more than 180. |
| 7 | Pieces could be transferred to the core itself and lost. | Rejected. |

## Added for Stage 1

`buyFor`, `setApprovalForAll` and `transferPiecesFrom`, `IRandomSource` with `BlockhashSource`, and the time limit on waves (`earlyWaves`, `earlyDays`).

An operator may transfer pieces but not redeem them. A refund for `buyFor` belongs to the recipient, not the payer.

## Block hash on Injective

On 29 December 2026 `BLOCKHASH` was probed with `eth_call` for blocks 1 to 256 back. Injective mainnet and testnet returned zero every time; Ethereum returned the correct hashes. `PREVRANDAO` is zero too, and the EIP-2935 history contract is not deployed. These are simulated calls: a real transaction may behave differently and has to be tried on the testnet. Deploying `BlockhashSource` is that test, because it reverts where the hash is zero.

Pyth Entropy did not list Injective on the same date. The drand beacon `evmnet` signs with BN254, and the pairing precompile needed to verify it answers on both Injective networks.

## Slither

0 open results with `slither .` (0.11.6). Explained and silenced:

- `timestamp`: used only for limits of a day or longer.
- `calls-loop`: one read per purchase, and the caller chooses how many to process.
- `reentrancy-benign`: the ticket has to exist before the purchase is stored; `buyFor` is `nonReentrant`.
- `incorrect-equality`: comparing a block hash with zero is the purpose of the check.
- `costly-loop` is excluded in `slither.config.json`: processing a queue means writing storage in a loop.

## Remaining risks

- **Randomness source.** Whoever creates a collection chooses it. A dishonest source can decide who gets which pieces, but it cannot take tokens. The site should show which sources are trusted.
- **Waiting out a bad result.** If nobody calls `settle` in time, an unlucky buyer gets a refund without the fee. The bot prevents this.
- **Block producers** can influence a block hash.
- **Rebasing tokens** whose balances shrink would leave the contract short. This cannot be detected on-chain.
- **Tokens sent directly** to the contract stay there forever: by rule 4 there is no function to withdraw them.
- **Early access and a per-wallet limit** for holders are in the spec but not in Stage 1. A per-wallet limit is easy to bypass with several wallets.
