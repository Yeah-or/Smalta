// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @title SmaltaCore (draft, NOT for mainnet)
/// @notice A picture is 100 pieces. Ownership is stored as a mask: bit pos = piece pos (0..99).
contract SmaltaCore is ReentrancyGuard {
    using SafeERC20 for IERC20;

    uint128 public constant FULL = (uint128(1) << 100) - 1;
    uint256 public constant REVEAL_DELAY = 2;
    uint256 public constant MAX_PIECES_PER_BUY = 100;
    uint256 public constant MAX_LOTS = 20;

    IERC20 public immutable backing;
    uint256 public immutable unit; // how much backing sits behind one piece
    uint256 public immutable pictures;
    uint256 public immutable waveSize;
    uint256 public immutable redeemFeeBps;
    address public immutable feeTo;
    address public immutable guardian;
    uint256 public immutable guardianUntil;

    struct Lot { uint16 picture; uint128 mask; }
    struct Ev { address who; uint40 target; uint16 count; uint16 openTo; bool isReturn; } // single event queue

    mapping(address => mapping(uint256 => uint128)) public pieces; // owner => picture => mask
    mapping(uint256 => uint128) public taken; // 0 = the whole picture is still in the pool
    uint16[] internal open; // pictures from opened waves that still have pieces left
    mapping(uint256 => Ev) public events_;
    mapping(uint256 => Lot[]) internal returned;
    uint256 public head;
    uint256 public tail;
    uint256 public openedPictures; // pictures opened logically (at purchase time)
    uint256 internal pushed;       // pictures already added to open (at queue processing time)
    uint256 public inPool;   // pieces in opened waves, including returned ones still waiting in the queue
    uint256 public reserved; // paid for but not yet revealed
    uint256 public issued;   // held by people
    bool public depositsPaused;

    event Bought(uint256 indexed id, address indexed who, uint256 count, uint256 targetBlock);
    event Dealt(uint256 indexed id, address indexed who, uint256 picture, uint128 mask);
    event PiecesMoved(address indexed from, address indexed to, uint256 indexed picture, uint128 mask);
    event Redeemed(address indexed who, uint256 count, uint256 paid, uint256 fee);

    error Paused(); error BadCount(); error NotEnough(); error NotOwner(); error TaxedToken(); error BadLot();

    constructor(IERC20 b, uint256 u, uint256 n, uint256 w, uint256 fee, address to, address g, uint256 guardDays) {
        require(u > 0 && n > 0 && n <= type(uint16).max && w > 0 && fee <= 500 && to != address(0));
        backing = b; unit = u; pictures = n; waveSize = w; redeemFeeBps = fee; feeTo = to;
        guardian = g; guardianUntil = block.timestamp + guardDays * 1 days;
        openedPictures = _min(w, n); inPool = openedPictures * 100;
    }

    // ---------- entry ----------
    function buy(uint256 count) external nonReentrant returns (uint256 id) {
        if (depositsPaused && block.timestamp < guardianUntil) revert Paused();
        if (count == 0 || count > MAX_PIECES_PER_BUY) revert BadCount();
        while (inPool < reserved + count && openedPictures < pictures) {
            uint256 end = _min(openedPictures + waveSize, pictures);
            inPool += (end - openedPictures) * 100; openedPictures = end;
        }
        if (inPool < reserved + count) revert NotEnough();
        uint256 before = backing.balanceOf(address(this));
        backing.safeTransferFrom(msg.sender, address(this), count * unit);
        if (backing.balanceOf(address(this)) != before + count * unit) revert TaxedToken();
        reserved += count;
        id = tail++;
        events_[id] = Ev(msg.sender, uint40(block.number + REVEAL_DELAY), uint16(count), uint16(openedPictures), false);
        emit Bought(id, msg.sender, count, block.number + REVEAL_DELAY);
    }

    /// @notice Anyone can advance the queue. Waves, returns and purchases are applied strictly in order,
    /// so later actions cannot change an outcome that has already been paid for.
    function settle(uint256 max) external nonReentrant returns (uint256 done) {
        while (done < max && head < tail) {
            Ev memory e = events_[head];
            if (e.isReturn) {
                Lot[] storage ls = returned[head];
                for (uint256 i; i < ls.length; ++i) _toPool(ls[i].picture, ls[i].mask);
                delete returned[head];
            } else {
                if (block.number <= e.target) break;
                bytes32 seed = _blockSeed(e.target);
                if (seed == 0) { events_[head].target = uint40(block.number + REVEAL_DELAY); break; }
                for (; pushed < e.openTo; ++pushed) open.push(uint16(pushed));
                _deal(head, e.who, e.count, uint256(keccak256(abi.encode(seed, head, address(this)))));
            }
            delete events_[head];
            ++head; ++done;
        }
    }

    // ---------- exit: never stops ----------
    function redeem(Lot[] calldata lots) external nonReentrant {
        uint256 count = _take(msg.sender, lots);
        issued -= count; inPool += count;
        uint256 id = tail++;
        events_[id] = Ev(msg.sender, 0, uint16(count), 0, true);
        for (uint256 i; i < lots.length; ++i) returned[id].push(lots[i]);
        uint256 gross = count * unit;
        uint256 fee = gross * redeemFeeBps / 10_000;
        if (fee > 0) backing.safeTransfer(feeTo, fee);
        backing.safeTransfer(msg.sender, gross - fee);
        emit Redeemed(msg.sender, count, gross - fee, fee);
    }

    // ---------- transfers ----------
    function transferPieces(address to, Lot[] calldata lots) external {
        require(to != address(0));
        _take(msg.sender, lots);
        for (uint256 i; i < lots.length; ++i) {
            pieces[to][lots[i].picture] |= lots[i].mask;
            emit PiecesMoved(msg.sender, to, lots[i].picture, lots[i].mask);
        }
    }

    // ---------- composition checks ----------
    function isOriginal(address who, uint256 picture) external view returns (bool) { return pieces[who][picture] == FULL; }

    function isMosaic(address who, Lot[] calldata lots) external view returns (bool) {
        if (lots.length < 2 || lots.length > MAX_LOTS) return false;
        uint128 u;
        for (uint256 i; i < lots.length; ++i) {
            uint128 m = lots[i].mask;
            if (m == 0 || u & m != 0 || pieces[who][lots[i].picture] & m != m) return false;
            if (i > 0 && lots[i].picture <= lots[i - 1].picture) return false;
            u |= m;
        }
        return u == FULL;
    }

    function setPaused(bool p) external { require(msg.sender == guardian && block.timestamp < guardianUntil); depositsPaused = p; }

    // ---------- internal ----------
    function _take(address from, Lot[] calldata lots) internal returns (uint256 count) {
        if (lots.length == 0 || lots.length > MAX_LOTS) revert BadLot();
        for (uint256 i; i < lots.length; ++i) {
            uint128 m = lots[i].mask; uint128 have = pieces[from][lots[i].picture];
            if (m == 0) revert BadLot();
            if (have & m != m) revert NotOwner();
            pieces[from][lots[i].picture] = have & ~m;
            count += _pop(m);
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
            uint128 strip;
            for (uint256 k; k < 10; ++k) {
                strip = free & (uint128(1023) << uint128(((row + k) % 10) * 10));
                if (strip != 0) break;
            }
            while (_pop(strip) > left) strip &= strip - 1; // the excess stays in the pool
            left -= _pop(strip);
            taken[p] |= strip;
            pieces[who][p] |= strip;
            if (taken[p] == FULL) { open[idx] = open[open.length - 1]; open.pop(); }
            emit Dealt(id, who, p, strip);
        }
        inPool -= count; reserved -= count; issued += count;
    }

    function _toPool(uint256 p, uint128 m) internal {
        if (taken[p] == FULL) open.push(uint16(p));
        taken[p] &= ~m;
    }

    function _min(uint256 a, uint256 b) internal pure returns (uint256) { return a < b ? a : b; }

    function _blockSeed(uint256 b) internal view virtual returns (bytes32) { return blockhash(b); }

    function _pop(uint256 x) internal pure returns (uint256 c) { while (x != 0) { x &= x - 1; ++c; } }
}
