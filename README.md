# Smalta

Smalta is an NFT protocol where a picture is split into 100 pieces. Pieces move between people and never burn. Collect them to build something whole:

- **Original:** all 100 pieces of one picture.
- **Mosaic:** all 100 positions filled with pieces from 2-20 different pictures, forming a unique image.
- **Large and giant:** 4 originals merge into one large NFT, 4 large ones into a giant. A merge can always be taken apart.

Every piece is backed by a fixed amount of an ERC-20 token held in the contract. Return the pieces and you get the token back, minus a small exit fee.

> **Status: early draft.** The code is unaudited and not deployed anywhere. Do not use it with real funds.

## How it works

1. `buy` takes the token and puts the purchase in a queue tied to a future block.
2. `settle`, callable by anyone, uses that block's hash to deal random pieces in strips of up to 10.
3. `transferPieces` moves pieces between people.
4. `redeem` returns pieces to the pool and pays the token back.

Ownership is stored as one 100-bit mask per person and picture, so moving 1 or 100 pieces of the same picture costs the same.

## What exists today

| Component | Purpose | State |
| --- | --- | --- |
| [`SmaltaCore`](src/SmaltaCore.sol) | Holds the token, tracks pieces | Draft |
| `SmaltaFactory` | Lets anyone create a collection | Planned |
| `SmaltaSeal` | Seals originals and mosaics into ERC-721 NFTs | Planned |
| `SmaltaMarket` | Swaps and trading | Planned |
| `SmaltaGrow` | Merges 4 into 1 and back | Planned |
| `SmaltaZap` | Buys pieces with INJ | Planned |

The first target network is Injective EVM. The full design, security rules and stages are in [SPEC.md](SPEC.md).

## Development

Requires [Foundry](https://book.getfoundry.sh/getting-started/installation).

```bash
git clone --recurse-submodules https://github.com/Yeah-or/Smalta.git
cd Smalta
forge build
```

There are no tests in the repository yet. They are part of Stage 1.
