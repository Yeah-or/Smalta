// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IRandomSource} from "./IRandomSource.sol";

/// @title SmaltaCore (unaudited, NOT for mainnet)
/// @notice A picture is 100 pieces. Ownership is stored as a mask: bit pos = piece pos (0..99).
/// @dev Every token in the contract is owed to somebody:
///   balance >= (issued + reserved) * unit + refundsOwed + feesOwed
/// The backing token must have a fixed balance: tokens that rebase downwards would break this and cannot be detected.
contract SmaltaCore is ReentrancyGuard {
    using SafeERC20 for IERC20;

    struct Config {
        IERC20 backing;
        uint256 unit; // how much backing sits behind one piece
        uint256 pictures;
        uint256 waveSize; // pictures opened at once
        uint256 redeemFeeBps;
        address feeTo;
        address guardian; // may pause purchases, zero = nobody
        uint256 guardDays;
        IRandomSource source;
        uint256 earlyWaves; // waves that may open during the first earlyDays
        uint256 earlyDays; // zero = no limit
    }

    struct Lot {
        uint16 picture;
        uint128 mask;
    }

    /// @dev One queue for purchases and returns, so their order is fixed.
    struct Ev {
        address who; // receives the pieces or the refund
        uint40 time;
        uint16 count;
        uint16 openTo; // pictures opened by the time of the purchase
        bool isReturn;
        uint256 ticket; // randomness ticket
    }

    uint128 public constant FULL = (uint128(1) << 100) - 1;
    uint256 public constant PIECES = 100;
    uint256 public constant MAX_PIECES_PER_BUY = 100;
    uint256 public constant MAX_LOTS = 20;
    uint256 public constant MAX_WAVE_SIZE = 100; // keeps the gas of one queue step bounded
    uint256 public constant MAX_FEE_BPS = 500;
    uint256 public constant MAX_GUARD_DAYS = 180;
    uint256 public constant MAX_EARLY_DAYS = 365;
    /// @notice A purchase still unrevealed after this long is refunded, even if the randomness source is broken.
    uint256 public constant REFUND_AFTER = 1 days;

    IERC20 public immutable backing;
    uint256 public immutable unit;
    uint256 public immutable pictures;
    uint256 public immutable waveSize;
    uint256 public immutable redeemFeeBps;
    address public immutable feeTo;
    address public immutable guardian;
    uint256 public immutable guardianUntil;
    IRandomSource public immutable source;
    uint256 public immutable earlyPictures;
    uint256 public immutable earlyUntil;

    mapping(address => mapping(uint256 => uint128)) public pieces; // owner => picture => mask
    mapping(address => mapping(address => bool)) public isApprovedForAll; // owner => operator
    mapping(uint256 => uint128) public taken; // 0 = the whole picture is still in the pool
    uint16[] internal open; // pictures from opened waves that still have pieces left

    mapping(uint256 => Ev) public queue;
    mapping(uint256 => Lot[]) internal returned;
    uint256 public head;
    uint256 public tail;

    uint256 public openedPictures; // opened logically (at purchase time)
    uint256 internal pushed; // already added to `open` (at queue processing time)
    uint256 public inPool; // pieces in opened waves, including returned ones still waiting in the queue
    uint256 public reserved; // paid for but not yet revealed
    uint256 public issued; // held by people

    mapping(address => uint256) public refundOf;
    uint256 public refundsOwed;
    uint256 public feesOwed;
    bool public depositsPaused;

    event Bought(uint256 indexed id, address indexed who, address indexed payer, uint256 count, uint256 ticket);
    event Dealt(uint256 indexed id, address indexed who, uint256 picture, uint128 mask);
    event Refunded(uint256 indexed id, address indexed who, uint256 count, uint256 amount);
    event RefundClaimed(address indexed who, uint256 amount);
    event PiecesMoved(address indexed from, address indexed to, uint256 indexed picture, uint128 mask);
    event PiecesReturned(uint256 indexed id, address indexed who, uint256 indexed picture, uint128 mask);
    event Redeemed(uint256 indexed id, address indexed who, uint256 count, uint256 paid, uint256 fee);
    event FeesClaimed(uint256 amount);
    event WaveOpened(uint256 openedPictures);
    event ApprovalForAll(address indexed owner, address indexed operator, bool approved);
    event DepositsPaused(bool paused);

    error BadConfig();
    error Paused();
    error BadCount();
    error NotEnough();
    error NotOwner();
    error NotApproved();
    error NotGuardian();
    error TaxedToken();
    error BadLot();
    error BadRecipient();
    error NothingToClaim();

    constructor(Config memory c) {
        if (address(c.backing).code.length == 0 || address(c.source).code.length == 0) revert BadConfig();
        if (c.unit == 0 || c.pictures == 0 || c.pictures > type(uint16).max) revert BadConfig();
        if (c.waveSize == 0 || c.waveSize > MAX_WAVE_SIZE) revert BadConfig();
        if (c.redeemFeeBps > MAX_FEE_BPS || c.feeTo == address(0) || c.feeTo == address(this)) revert BadConfig();
        if (c.guardDays > MAX_GUARD_DAYS || c.earlyDays > MAX_EARLY_DAYS) revert BadConfig();
        if (c.earlyDays > 0 && c.earlyWaves == 0) revert BadConfig();

        backing = c.backing;
        unit = c.unit;
        pictures = c.pictures;
        waveSize = c.waveSize;
        redeemFeeBps = c.redeemFeeBps;
        feeTo = c.feeTo;
        guardian = c.guardian;
        guardianUntil = block.timestamp + c.guardDays * 1 days;
        source = c.source;
        earlyPictures = _min(c.earlyWaves * c.waveSize, c.pictures);
        earlyUntil = block.timestamp + c.earlyDays * 1 days;

        openedPictures = _min(c.waveSize, c.pictures);
        inPool = openedPictures * PIECES;
    }

    // ---------- entry ----------

    function buy(uint256 count) external returns (uint256 id) {
        return buyFor(msg.sender, count);
    }

    /// @notice Pay for somebody else. The pieces, and a refund if there is one, belong to `to`.
    function buyFor(address to, uint256 count) public nonReentrant returns (uint256 id) {
        // slither-disable-next-line timestamp (a limit of months, seconds do not matter)
        if (depositsPaused && block.timestamp < guardianUntil) revert Paused();
        if (count == 0 || count > MAX_PIECES_PER_BUY) revert BadCount();
        if (to == address(0) || to == address(this)) revert BadRecipient();

        _openWaves(reserved + count);
        reserved += count;
        id = tail++;
        // The source is fixed by the collection and every function that changes balances is nonReentrant.
        // slither-disable-next-line reentrancy-benign
        uint256 ticket = source.commit();
        queue[id] = Ev({
            who: to,
            time: uint40(block.timestamp),
            count: uint16(count),
            openTo: uint16(openedPictures),
            isReturn: false,
            ticket: ticket
        });
        emit Bought(id, to, msg.sender, count, ticket);

        uint256 price = count * unit;
        uint256 before = backing.balanceOf(address(this));
        backing.safeTransferFrom(msg.sender, address(this), price);
        if (backing.balanceOf(address(this)) != before + price) revert TaxedToken();
    }

    /// @notice Anyone can advance the queue. Waves, returns and purchases are applied strictly in order,
    /// so later actions cannot change an outcome that has already been paid for.
    /// @dev A purchase ends in exactly one of two ways: dealt from its seed, or refunded in full because the seed is
    /// unavailable or REFUND_AFTER has passed. It is never given a second seed.
    function settle(uint256 max) external nonReentrant returns (uint256 done) {
        while (done < max && head < tail) {
            uint256 id = head;
            Ev memory e = queue[id];
            if (e.isReturn) {
                Lot[] storage ls = returned[id];
                uint256 n = ls.length;
                for (uint256 i; i < n; ++i) {
                    _toPool(ls[i].picture, ls[i].mask);
                }
                delete returned[id];
            } else {
                IRandomSource.Status status = IRandomSource.Status.Unavailable;
                bytes32 seed = 0;
                // After the deadline the source is not called at all, so a broken one cannot block the queue.
                // One view call per purchase, and `max` lets the caller choose how many.
                // slither-disable-next-line calls-loop,timestamp
                if (block.timestamp < e.time + REFUND_AFTER) (status, seed) = source.read(e.ticket);
                if (status == IRandomSource.Status.Pending) break;

                for (; pushed < e.openTo; ++pushed) {
                    open.push(uint16(pushed));
                }
                if (status == IRandomSource.Status.Ready) {
                    _deal(id, e.who, e.count, uint256(keccak256(abi.encode(seed, id, address(this)))));
                } else {
                    _refund(id, e.who, e.count);
                }
            }
            delete queue[id];
            ++head;
            ++done;
        }
    }

    // ---------- exit: never stops ----------

    function redeem(Lot[] calldata lots) external nonReentrant {
        uint256 count = _take(msg.sender, lots);
        issued -= count;
        inPool += count;
        uint256 id = tail++;
        queue[id] = Ev({
            who: msg.sender, time: uint40(block.timestamp), count: uint16(count), openTo: 0, isReturn: true, ticket: 0
        });
        for (uint256 i; i < lots.length; ++i) {
            returned[id].push(lots[i]);
            emit PiecesReturned(id, msg.sender, lots[i].picture, lots[i].mask);
        }
        uint256 gross = count * unit;
        uint256 fee = gross * redeemFeeBps / 10_000;
        // The fee is only recorded here: a fee address that cannot receive tokens must not block the exit.
        feesOwed += fee;
        emit Redeemed(id, msg.sender, count, gross - fee, fee);
        backing.safeTransfer(msg.sender, gross - fee);
    }

    /// @notice Pays out the refund of `who`. Anyone may call it, the tokens go only to `who`.
    function claimRefund(address who) external nonReentrant {
        uint256 amount = refundOf[who];
        if (amount == 0) revert NothingToClaim();
        refundOf[who] = 0;
        refundsOwed -= amount;
        emit RefundClaimed(who, amount);
        backing.safeTransfer(who, amount);
    }

    /// @notice Sends collected fees to `feeTo`. Anyone may call it.
    function claimFees() external nonReentrant {
        uint256 amount = feesOwed;
        if (amount == 0) revert NothingToClaim();
        feesOwed = 0;
        emit FeesClaimed(amount);
        backing.safeTransfer(feeTo, amount);
    }

    // ---------- transfers ----------

    function transferPieces(address to, Lot[] calldata lots) external {
        _move(msg.sender, to, lots);
    }

    function transferPiecesFrom(address from, address to, Lot[] calldata lots) external {
        if (msg.sender != from && !isApprovedForAll[from][msg.sender]) revert NotApproved();
        _move(from, to, lots);
    }

    /// @notice Lets `operator` transfer all pieces of the caller. It does not let the operator redeem them.
    function setApprovalForAll(address operator, bool approved) external {
        isApprovedForAll[msg.sender][operator] = approved;
        emit ApprovalForAll(msg.sender, operator, approved);
    }

    // ---------- composition checks ----------

    function isOriginal(address who, uint256 picture) external view returns (bool) {
        return pieces[who][picture] == FULL;
    }

    /// @param lots must be sorted by picture, without repeats
    function isMosaic(address who, Lot[] calldata lots) external view returns (bool) {
        if (lots.length < 2 || lots.length > MAX_LOTS) return false;
        uint128 u = 0;
        for (uint256 i; i < lots.length; ++i) {
            uint128 m = lots[i].mask;
            if (m == 0 || u & m != 0 || pieces[who][lots[i].picture] & m != m) return false;
            if (i > 0 && lots[i].picture <= lots[i - 1].picture) return false;
            u |= m;
        }
        return u == FULL;
    }

    // ---------- guardian ----------

    /// @notice Stops purchases only. Loses all effect at `guardianUntil`.
    function setPaused(bool p) external {
        // slither-disable-next-line timestamp (a limit of months, seconds do not matter)
        if (msg.sender != guardian || block.timestamp >= guardianUntil) revert NotGuardian();
        depositsPaused = p;
        emit DepositsPaused(p);
    }

    // ---------- internal ----------

    /// @dev Opens waves until the pool covers `need` pieces, or reverts.
    function _openWaves(uint256 need) internal {
        // slither-disable-next-line timestamp (a limit of days, seconds do not matter)
        uint256 limit = block.timestamp < earlyUntil ? earlyPictures : pictures;
        uint256 opened = openedPictures;
        uint256 pool = inPool;
        if (pool >= need) return;
        while (pool < need && opened < limit) {
            uint256 end = _min(opened + waveSize, limit);
            pool += (end - opened) * PIECES;
            opened = end;
            emit WaveOpened(end);
        }
        if (pool < need) revert NotEnough();
        openedPictures = opened;
        inPool = pool;
    }

    function _take(address from, Lot[] calldata lots) internal returns (uint256 count) {
        if (lots.length == 0 || lots.length > MAX_LOTS) revert BadLot();
        for (uint256 i; i < lots.length; ++i) {
            uint128 m = lots[i].mask;
            uint128 have = pieces[from][lots[i].picture];
            if (m == 0) revert BadLot();
            if (have & m != m) revert NotOwner();
            pieces[from][lots[i].picture] = have & ~m;
            count += _pop(m);
        }
    }

    function _move(address from, address to, Lot[] calldata lots) internal {
        if (to == address(0) || to == address(this)) revert BadRecipient();
        _take(from, lots);
        for (uint256 i; i < lots.length; ++i) {
            pieces[to][lots[i].picture] |= lots[i].mask;
            emit PiecesMoved(from, to, lots[i].picture, lots[i].mask);
        }
    }

    function _deal(uint256 id, address who, uint256 count, uint256 seed) internal {
        uint256 left = count;
        while (left > 0) {
            seed = uint256(keccak256(abi.encode(seed)));
            uint256 idx = seed % open.length;
            uint256 p = open[idx];
            uint128 free = FULL & ~taken[p];
            uint256 row = (seed >> 128) % 10; // random strip, then the first non-empty one going around
            uint128 strip = 0;
            for (uint256 k; k < 10; ++k) {
                strip = free & (uint128(1023) << uint128(((row + k) % 10) * 10));
                if (strip != 0) break;
            }
            uint256 size = _pop(strip);
            for (; size > left; --size) {
                strip &= strip - 1; // the excess stays in the pool
            }
            left -= size;
            taken[p] |= strip;
            pieces[who][p] |= strip;
            if (taken[p] == FULL) {
                open[idx] = open[open.length - 1];
                open.pop();
            }
            emit Dealt(id, who, p, strip);
        }
        inPool -= count;
        reserved -= count;
        issued += count;
    }

    /// @dev Only records the debt: a recipient that cannot receive tokens must not block the queue.
    function _refund(uint256 id, address who, uint256 count) internal {
        uint256 amount = count * unit;
        reserved -= count;
        refundOf[who] += amount;
        refundsOwed += amount;
        emit Refunded(id, who, count, amount);
    }

    function _toPool(uint256 p, uint128 m) internal {
        if (taken[p] == FULL) open.push(uint16(p));
        taken[p] &= ~m;
    }

    function _min(uint256 a, uint256 b) internal pure returns (uint256) {
        return a < b ? a : b;
    }

    function _pop(uint256 x) internal pure returns (uint256 c) {
        while (x != 0) {
            x &= x - 1;
            ++c;
        }
    }
}
