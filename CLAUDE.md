# Smalta

NFT protocol: a picture is split into 100 pieces that people trade and assemble into originals or mosaics. Four originals merge into a larger NFT. Read [SPEC.md](SPEC.md) before changing anything; it is the source of truth.

Everything in this repository is written in English: code, comments, docs, commits.

## Commands

```bash
git submodule update --init   # dependencies
forge build
forge test
FOUNDRY_PROFILE=deep forge test   # slow, before a merge
slither .                         # must report 0 results
```

## Stages

Work on one stage from SPEC.md at a time, on its own branch. The next stage starts only when the current one's "Done when" check passes. Stage 1 (Core) is written and tested; its review is in [docs/stage-1-review.md](docs/stage-1-review.md).

All code is unaudited.

Assume `BlockhashSource` does not work on Injective: `BLOCKHASH` returned zero there in simulated calls. Use `DrandSource` there, see [docs/drand-source.md](docs/drand-source.md). It needs a bot that calls `deliver` for every round that has purchases, then `settle`.

## Security rules every test suite must check

1. The contract holds at least (issued + reserved pieces) × `unit` tokens, plus unclaimed refunds and fees.
2. Every piece is in exactly one place: the pool, one person, the return queue or one sealed NFT.
3. Exit always works, even during a pause. Purchases that cannot be revealed are refunded.
4. No function lets an owner or guardian take other people's tokens.
5. A purchase outcome depends only on what was queued before it and on a random number unknown at payment time.
6. Fee-on-transfer tokens are rejected.

## Forbidden

- Upgradeable proxies.
- Functions that withdraw other people's tokens.
- Mainnet deployment before an independent audit. Only the audited code is deployed.
- Private keys or seed phrases anywhere in the repository or chat.
- Randomness from the time, block number or `prevrandao` in the same transaction as the payment.
- Exchange prices inside SmaltaCore. The rate "piece = N tokens" is fixed.
- Storing NFTs or tokens in SmaltaMarket.
- Injective-only code in SmaltaCore. Network specifics belong in SmaltaZap and deployment settings.
