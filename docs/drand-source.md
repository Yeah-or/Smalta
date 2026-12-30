# DrandSource: randomness for Injective

An internal review, not an independent audit.

[drand](https://docs.drand.love) is a public beacon run by a group of independent organisations. Its network `evmnet` signs the next round number every 3 seconds with a BN254 key, which a contract can check cheaply.

## How it works

1. **Payment.** `commit` picks the first round published at least `delay` seconds after the block time.
2. **Delivery.** Once drand publishes the round, anyone calls `deliver(round, sigX, sigY)`. The contract checks the signature and stores `sha256(signature)`, the same randomness drand publishes, so anyone can compare the two.
3. **Reveal.** Anyone calls `settle` on the collection.

A round has exactly one valid signature, so whoever delivers it can only delay the result, not choose it. A delivered round never changes. There is no owner, and one deployment can serve every collection on a network.

The constructor checks a real signature and a wrong one. It refuses networks where the precompiles are missing or broken.

## For the bot

- `GET https://api.drand.sh/v2/beacons/evmnet/rounds/<round>` returns the 64-byte signature: `sigX` is the first half, `sigY` the second. The round is the `ticket` in the `Bought` event.
- One delivery serves all purchases of that round in all collections that use this contract.
- After an outage deliver the old rounds: drand keeps them. SmaltaCore refunds a purchase that is still unrevealed after 1 day.

## Delay

Allowed: 10 seconds to 1 hour. Recommended for Injective: 15 seconds. On 29 December 2026 its latest block was 0.9-2.5 seconds behind real time in 24 samples, network latency included.

## Checks

- 40 real rounds from the drand API are accepted, and the stored value equals the published randomness.
- Forged signatures are rejected: another round, a negated point, a point off the curve, coordinates above the field order, zero, the generator.
- Hashing to the curve gave the same result as [randa-mu/bls-solidity](https://github.com/randa-mu/bls-solidity) for 5,000 random messages. That library is not part of this repository.
- 19 deliberate bugs in the source and the library were all caught by the tests.
- `slither .` reports 0 results. `low-level-calls` is silenced at the three precompile calls, because precompiles have no interface.
- **Injective, simulated only.** `eth_call` against mainnet and testnet deployed the contract, accepted the latest real round and rejected four forged ones. No real transaction has been sent.

| Action | Gas |
| --- | --- |
| Delivering a round | up to 194k, plus 21k for the transaction |
| Deployment | 1.23M |

## Remaining risks

- **drand operators.** If enough of them work together they know rounds in advance. The threshold is public, and nobody at Smalta controls it.
- **Network clock.** The result is unknown at payment time only while the network clock is less than `delay` behind real time. After a halt the first block may carry a time from before it, and a buyer in that block could already know the round. Pause purchases before planned halts. An unplanned halt is not covered, and neither is a planned one once the guardian's term is over.
- **drand stops or changes its key.** Purchases are refunded after 1 day. The collection cannot switch to another source, so no new pieces could be sold, but exits keep working.
- **Nobody delivers.** A buyer with an unlucky result gets a refund without the fee if nobody delivers and settles within a day. Any other person can do both.
