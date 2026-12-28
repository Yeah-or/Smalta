# Smalta

NFT protocol: a picture is split into 100 pieces that people trade and assemble into originals or mosaics. Four originals merge into a larger NFT. Read [SPEC.md](SPEC.md) before changing anything; it is the source of truth.

Everything in this repository is written in English: code, comments, docs, commits.

## Commands

```bash
git submodule update --init   # dependencies
forge build
forge test
```

## Stages

Work on one stage from SPEC.md at a time, on its own branch. The next stage starts only when the current one's "Done when" check passes. Current stage: 1 (Core), not started.

`src/SmaltaCore.sol` is an unaudited draft. Do not trust it: review it before building on it.

## Security rules every test suite must check

1. The contract holds at least (issued + reserved pieces) × `unit` tokens.
2. Every piece is in exactly one place: the pool, one person, the return queue or one sealed NFT.
3. Exit always works, even during a pause.
4. No function lets an owner or guardian take other people's tokens.
5. A purchase outcome depends only on what was queued before it and on a future block's hash.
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
