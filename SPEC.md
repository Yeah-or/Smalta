# Smalta: specification

28 December 2026 · Egor

## The idea in one minute

Smalta splits a picture into 100 pieces that move between people but never burn. People assemble them into an original or a mosaic.

- **Entry and exit.** A person deposits a token into the contract (in the first collection it is $PIP) and receives pieces. They return pieces and get the token back minus a small fee.
- **Original.** All 100 pieces of one picture.
- **Mosaic.** All 100 positions covered by pieces from different pictures.
- **Growth.** 4 originals merge into a large one, 4 large ones into a giant. Nothing is burned, and a merge can be taken apart.
- **Openness.** Anyone can create a new collection, without permission.

The main difference from ERC-404 and uPEG: there, a picture burns when its owner sells part of a token. In Smalta a piece moves to another person and can be bought back. A quick search on 26 December 2026 found no exact equivalent, but that does not prove Smalta is the first.

## Decisions and open questions

Six decisions are already made. Another six are the working baseline until they are changed.

| Topic | Decision | Status |
| --- | --- | --- |
| Technology name | Smalta | Decided |
| First network | Injective EVM, other networks later | Decided |
| Access | Anyone creates a collection through the factory | Decided |
| First collection | 323 pictures, 5000×5000 pixels | Decided |
| Merging | 4 pure originals produce 1 new one | Decided |
| Mosaic | Exists alongside merging | Decided |
| Link to Pip | There is no second token: pieces are issued against $PIP held in the contract | Proposed |
| Growth levels | Small (1), large (4), giant (16) | Proposed |
| Distribution | In strips of 10 pieces, in waves of 17 pictures | Proposed |
| Exit fee | 2%, hard maximum of 5% in the code | Proposed |
| Code upgrades | None. A new version = a new factory | Proposed |
| Emergency pause | Stops purchases only, disappears by itself after 180 days | Proposed |

**To decide before mainnet:**

- [ ] How much $PIP one picture costs
- [ ] Sprout's consent to an NFT featuring Pip
- [ ] Who holds the emergency pause key (2-3 people)
- [ ] Where the fee goes: burn, author or protocol
- [ ] Name of the first collection (working title: Pipzzle)

## Rules

Every piece has a picture number and a position from 0 to 99 in a 10×10 grid. The position never changes.

| State | Condition | What can be done |
| --- | --- | --- |
| Loose | Has gaps or duplicates | Swap, sell, return to the contract |
| Mosaic | 100 distinct positions from 2-20 pictures | Seal into an NFT, unseal |
| Original | 100 positions of one picture | Seal into an NFT, merge with others |
| Large | 4 sealed originals | Merge or take apart |
| Giant | 4 large ones | Take apart |

- **Sealing.** The pieces are tucked inside an NFT, so they cannot be sold off in parts by accident. Unsealing returns the same pieces.
- **Swapping.** All pieces have the same base value, so duplicates are swapped 1 for 1. Paying extra for a rare position is possible.
- **Golden seams.** If an original was unsealed, and some of its pieces went to other people and came back, golden lines are drawn at those positions. This is decoration and does not affect money.
- **Inheritance.** A large one takes one trait from each of its four parents: palette, head, item, background. The owner chooses the order of the parents.
- **A mosaic blocks originals.** While it is sealed, nobody can complete the pictures its pieces were taken from. This is part of the game.

## Distributing pieces

Pieces should be issued in strips of 10, and pictures opened in waves of 17. Otherwise an original is almost impossible to assemble.

| How pieces are distributed | Most pieces of one picture right away | How many people must be persuaded for an original |
| --- | --- | --- |
| 1 piece at a time, all 323 pictures open | 3 of 100 | 84 |
| 10 at a time, all 323 open | 11 of 100 | 9 |
| 10 at a time, waves of 17 pictures | 22 of 100 | 6 |

These are averages from our own simulation: each buyer takes 100 pieces, and all open pictures are sold out. 100 random pieces cover 63-66 positions on average, so even a mosaic requires swapping.

- **Strip** = one row of a picture. The minimum purchase on the site is 10 pieces. People can transfer even a single piece to each other.
- **Wave** = 17 pictures. A collection of 323 divides evenly into 19 waves. The next one opens when the previous one runs short.
- **Returned pieces** go back into the pool and are given to the next buyers.

### Fair randomness

Purchase and reveal happen in two steps so that a bot cannot see the result in advance.

1. A person pays. The contract puts them in a queue and records a random number that does not exist yet: a future round of the public drand beacon, or a future block on networks where `BlockhashSource` works.
2. Once it exists, anyone calls `settle`, and the pieces are determined from it. With drand somebody first brings the signed round to `DrandSource`, which checks the signature.
3. If the randomness is unavailable, or the purchase is still unrevealed after 1 day, `settle` refunds it in full instead. A purchase never gets a second random number.
4. Purchases, returns and wave openings are processed in one queue, strictly in order. Actions after payment do not change what has already been bought.

**Known limits:**

- **On Injective the block hash appears to be unavailable.** On 29 December 2026 `BLOCKHASH` returned zero for every block in simulated calls on both mainnet and testnet, while the same probe on Ethereum returned real hashes. Collections there use [`DrandSource`](src/random/DrandSource.sol). In simulated calls it accepted a real drand round and rejected forged ones on both Injective networks. A real testnet transaction still has to confirm this. Details are in [docs/drand-source.md](docs/drand-source.md).
- With drand a reveal takes at least 15 seconds with the recommended delay, not a second or two.
- With drand a late result can still be delivered, so a buyer can wait out an unlucky one only if nobody delivers and settles it for a whole day.
- Pause purchases before a planned network halt. The first block after it may carry an old time, and then the drand round may already be known.
- On networks with a working block hash it is available for 256 blocks. A bot must run continuously, otherwise a buyer can wait out an unlucky result and get a refund.
- A validator can theoretically influence a block hash. Expensive collections should use drand.
- People will keep the beautiful pieces and return the dull ones, so the pool gets worse over time. The 2% fee and art without empty areas hold this back.

## Contracts

Only SmaltaCore holds other people's tokens. The other contracts are small and added separately, so the first audit will be cheaper.

Smalta contracts and the links between them; money lives only in SmaltaCore:

| Component | Role |
| --- | --- |
| Site | Buying, assembling, gallery |
| Bot and indexer | Advances the queue, knows who owns which pieces |
| SmaltaFactory | Creates collections, no permission needed |
| SmaltaCore | Holds the token and piece accounting: purchase, reveal, exit, transfer |
| SmaltaZap | INJ into pieces in one operation |
| SmaltaMarket | Swaps and trading, stores nothing |
| SmaltaSeal (ERC-721) | Sealed originals and mosaics, visible to NFT marketplaces |
| SmaltaGrow | 4 into 1, can be taken apart |

### Key decision: accounting with masks

Ownership is not recorded separately for each piece. For each "person + picture" pair there is a single 100-bit number: if a bit is set, the piece is yours.

```solidity
uint128 constant FULL = (uint128(1) << 100) - 1;
mapping(address => mapping(uint256 => uint128)) pieces; // owner => picture => mask
mapping(uint256 => uint128) taken;                      // what has already left the pool

// original:  pieces[who][picture] == FULL
// mosaic:    masks do not overlap and together make FULL
```

Transferring 1 or 100 pieces of one picture costs the same, and fragmentation of the collection does not change that.

### SmaltaCore functions

| Function | Who calls it | What it does |
| --- | --- | --- |
| `buy(count)` | Anyone | Accepts the token, queues the purchase |
| `buyFor(to, count)` | Anyone | The same for another address; pieces and any refund belong to `to` |
| `settle(max)` | Anyone, usually the bot | Processes the queue in order, issues pieces or records refunds |
| `claimRefund(who)` | Anyone | Sends `who` their refund |
| `claimFees()` | Anyone | Sends collected fees to the fee address |
| `redeem(lots)` | Owner | Takes the pieces, returns the token minus the fee |
| `transferPieces(to, lots)` | Owner | Transfers pieces |
| `transferPiecesFrom(from, to, lots)` | Owner or approved operator | Transfers pieces |
| `setApprovalForAll(operator, approved)` | Owner | Lets an operator transfer pieces, but not redeem them |
| `isOriginal`, `isMosaic` | Anyone | Checks composition |
| `setPaused(bool)` | Guardian, first 180 days | Stops `buy` only |

`lots` is a list of "picture, mask" pairs, up to 20 at a time.

### State of the core

Stage 1 is written: [`src/SmaltaCore.sol`](src/SmaltaCore.sol) with approvals, purchase for another address, a time limit on waves and a replaceable randomness source. What changed compared with the first draft and why is in [docs/stage-1-review.md](docs/stage-1-review.md).

| Action | Gas |
| --- | --- |
| Purchase | 136k |
| Revealing 10 pieces | 92-126k |
| Revealing 100 pieces | 241-379k |
| Revealing 100 pieces, worst case (pool of single pieces) | 3.7M |
| Transfer within one picture | 64k |
| Exit with pieces of one picture | 176k |
| Exit with pieces of 14 pictures at once | 654k |

At a gas price of 0.16 nINJ [from the Injective documentation](https://docs.injective.network/developers-evm/evm-equivalence), revealing 100 pieces normally costs about 0.00006 INJ.

**What is not there yet:** the factory, sealing, swapping, merging and buying with INJ.

### What to add

- **SmaltaFactory.** Deploys a core with immutable parameters: token, piece price, number of pictures, wave size, fee, metadata link and metadata hash.
- **SmaltaSeal.** Takes a mask from `pieces` and issues an ERC-721. For a mosaic it stores a hash of the composition. For golden seams it remembers which pieces left the picture after unsealing.
- **SmaltaMarket.** Signed EIP-712 offers: "I give these pieces, I want those, with this much extra". The swap is one operation, with a fee of up to 2%.
- **SmaltaGrow.** Accepts 4 sealed originals and issues a large one. Merges four large ones into a giant. Taking one apart returns the same NFTs.
- **SmaltaZap.** Buys the collection's token with INJ through Choice and immediately calls `buy` for the buyer. Has a minimum amount and a deadline.

## Security

The goal: the contract is hard to break, little can be stolen, and people can always take back what is theirs. Not even an audit gives a full guarantee.

**Rules every test must check:**

1. The contract holds no fewer tokens than (issued pieces + paid but unrevealed pieces) × piece price, plus unclaimed refunds and fees.
2. Every piece has exactly one location: the pool, one person, the return queue or one sealed NFT.
3. Exit always works, even during a pause. A paid purchase that cannot be revealed is refunded.
4. There is no function that lets the owner or guardian take other people's tokens.
5. The outcome of a purchase depends only on what was in the queue before it and on a random number unknown at payment time. The only alternative is a full refund.
6. Fee-on-transfer tokens are rejected: the amount must arrive in full.

**What not to do:**

- Do not take randomness from the time, block number or `prevrandao` in the same operation as the payment.
- Do not read an exchange price inside SmaltaCore. The rate "piece = N tokens" is fixed.
- Do not add upgradeable proxies.
- Do not store NFTs or tokens in SmaltaMarket. In October 2026 it was the [Talis marketplace and auction contracts](https://cryptobriefing.com/talis-protocol-pauses-listings-nft-exploit/), which held other people's NFTs, that lost about 5,700 of them.

### Order of checks

1. Unit tests, fuzzing and invariants in Foundry.
2. Slither static analysis, every finding fixed or explained.
3. Testnet with real people for 1-2 weeks.
4. Independent audit. Simple contracts up to 500 lines cost [roughly $3,000-10,000](https://blog.securedapp.io/smart-contract-security-audit-cost-2026/), systems of several contracts $10,000-30,000.
5. After the audit, exactly the audited code goes to mainnet.

The site, X, GitHub and the domain need two-factor protection: a fake page will rob people even if the contract is sound.

## Injective and multichain

We start on Injective EVM. The same code is later deployed to other EVM networks without a rewrite.

| Parameter | Mainnet | Testnet |
| --- | --- | --- |
| Chain ID | 1776 | 1439 |
| RPC | `https://sentry.evm-rpc.injective.network/` | `https://k8s.testnet.json-rpc.injective.network/` |
| Explorer | `https://blockscout.injective.network/` | `https://testnet.blockscout.injective.network/` |
| Test INJ | none | `https://testnet.faucet.injective.network/` |

Data from the [Injective documentation](https://docs.injective.network/developers-evm/network-information.md).

### Three levels of multichain

1. **The same contracts on different networks.** Each collection has one home network. No bridges are needed, so there are almost no new risks. We do this after launching on Injective.
2. **Sealed NFTs travel.** An original or mosaic is locked at home and a copy appears on another network. LayerZero [supports Injective EVM](https://docs.layerzero.network/v2/developers/evm/oft/quickstart) (endpoint 30394), but the Injective testnet is not in their table. This is a separate stage with a separate audit.
3. **Pieces on all networks at once.** We do not do this. A bridge bug would break the rule "one piece in one place".

Solana and other non-EVM networks need a separate program written from scratch.

### What to build in from the start

- SmaltaCore contains nothing that works only on Injective. Network specifics live in SmaltaZap and in the deployment settings.
- Randomness goes into a separate `IRandomSource` module, chosen when a collection is created. On some networks hashes and block numbers behave differently.
- The reveal delay is a parameter of the randomness source, not a constant in the code.

## Art and metadata

All pictures in a collection are drawn on one framework: eyes, mouth, head and shoulders sit in the same places. Then a mix of pieces forms a new character, not a mess.

- **Size.** 5000×5000 pixels, sRGB, WebP. One piece is 500×500.
- **Grid.** 10×10, counted left to right, top to bottom. Row = strip.
- **Zones by row:** 1-3 ears or hat, 4-6 eyes, 6-8 mouth, 8-10 shoulders.
- **Style.** One light source, one manner, detail in every cell, no large empty backgrounds.
- **Families.** 17 colour families of 19 characters = 323. Each wave of 17 pictures takes one character from each family.
- **Check.** First, 6 trial pictures. A script mixes them into hundreds of mosaics, and you look for lines that do not meet. The remaining 317 come only after that.

### Where the files live

Full pictures go to Arweave, and the site shows a light version. There is no need to cut them into 100 files: the site takes the required area by coordinates.

```json
{
  "id": 7,
  "name": "Pip #7",
  "image": "ar://<hash>/7.webp",
  "preview": "ar://<hash>/7_1000.webp",
  "sha256": "<file hash>",
  "family": "forest",
  "traits": { "palette": "forest", "head": "mushroom", "item": "watering can", "background": "glade" }
}
```

The contract stores a link to the folder and one hash of the whole set. This shows that the pictures were not swapped after launch.

Large and giant pictures are drawn from layers based on the parents' traits, so the layers (palette, head, item, background) must be stored separately from the very beginning.

## The first collection on $PIP

We do not issue a new token: the 323 pictures are bought with $PIP, and that $PIP stays in the contract while a person holds the pieces.

$PIP contract: `0x3856aB1462eF49A6cD2A861179a2f7f9f201C01A` (Injective EVM).

| Per picture, $PIP | Per piece, $PIP | Locked if all 323 are taken | Share of 1 billion |
| --- | --- | --- | --- |
| 100,000 | 1,000 | 32.3M | 3.2% |
| 500,000 | 5,000 | 161.5M | 16.2% |
| 1,000,000 | 10,000 | 323M | 32.3% |

- **Start.** Only two waves, i.e. 34 pictures, are open for the first month. If something goes wrong, losses will be small. In the core these are `earlyWaves` and `earlyDays`.
- **Holders.** Early access and a per-wallet limit.
- **Sprout.** Pip is their mascot, so their consent is required.
- **Honesty.** Update the Pippaper: previously Pip had no NFT or mechanics. Saying "part of $PIP is locked" is fine, promising price growth is not.
- **Buying with INJ.** SmaltaZap works through Choice, whose v2 is [already on mainnet](https://github.com/DefiLlama/DefiLlama-Adapters/pull/20971). The pool is small, so protection against a bad rate is mandatory.

## Stages

Every stage ends with a check. Until it passes, the next one does not start.

1. **Core.** SmaltaCore in Foundry with approvals, purchase for another address and a randomness module. *Done when:* all six security rules are checked by invariant tests, and Slither has no open findings.
2. **Factory and sealing.** SmaltaFactory and SmaltaSeal. *Done when:* a stranger's wallet has created a collection by itself, and unsealing returned the same pieces.
3. **Testnet.** Site, queue bot, indexer, fake $PIP. *Done when:* a stranger on a phone bought, assembled and exited without hints, and purchases on Injective are revealed from drand rounds in real transactions.
4. **Swapping.** SmaltaMarket. *Done when:* two people have swapped duplicates, and a cancelled or expired offer cannot be executed.
5. **Growth.** SmaltaGrow and drawing the large picture from layers. *Done when:* 4 into 1 and back returns the same NFTs.
6. **Buying with INJ.** SmaltaZap. *Done when:* a bad rate cancels the whole operation.
7. **Audit and mainnet.** First SmaltaCore, SmaltaFactory and SmaltaSeal, the rest later. *Done when:* the report is published and the code on the network matches the audited code.
8. **Other EVM networks.** Only after stable operation on Injective.

In parallel with Stage 1, it is worth showing people a simple demo without a blockchain. If they do not want to swap pieces, it is too early to pay for an audit.

## How to start in Claude Code

1. Open this repository in Claude Code and send the prompt below.
2. For the testnet, create a separate new wallet with no real money. Never paste the seed phrase or private keys into the chat or the repository.

```text
Read SPEC.md in full. This is the Smalta protocol. Right now we are doing Stage 1 (Core) only.

First show a short plan and name everything in the specification that is contradictory or dangerous. Wait for my answer.

Then:
1. Check the Foundry project and CLAUDE.md against the rules in SPEC.md.
2. Take src/SmaltaCore.sol as a draft. Do not trust it: review it as an auditor and list the weak points.
3. Add buyFor, setApprovalForAll, IRandomSource and a time limit on waves.
4. Write unit tests, fuzzing and invariant tests for all 6 rules in the "Security" section.
5. Run Slither and close the findings.

Forbidden: proxies, functions that withdraw other people's tokens, mainnet deployment, keys in the repository.

At the end, give a report in plain language: what was done, what was not, which risks remain. Work in a separate branch.
```

The Injective EVM skill [from InjectiveLabs](https://skills.sh/injectivelabs/agent-skills/injective-evm-developer) can be added like this:

```bash
npx skills add https://github.com/injectivelabs/agent-skills --skill injective-evm-developer
```

Start each following stage in a new session: "Read SPEC.md and CLAUDE.md, we are doing Stage 2".
