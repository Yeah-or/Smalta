// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {IRandomSource} from "../IRandomSource.sol";
import {BlsBn254} from "./BlsBn254.sol";

/// @title DrandSource
/// @notice Uses the public drand beacon `evmnet`. The ticket is the number of a round that is not published yet.
/// @dev Every 3 seconds the drand network signs the next round number. Anyone brings the signature here and the
/// contract checks it, so whoever delivers it can only delay a result, not choose it. There is no owner, and one
/// deployment can serve every collection on a network.
///
/// It relies on two things. Fewer than the threshold of drand operators work together: otherwise they know rounds
/// in advance. And the network clock is less than `delay` behind real time: a buyer who sees a round before the
/// block that takes the payment knows the result. The first block after a network halt can break the second one.
contract DrandSource is IRandomSource {
    // Chain 04f1e9062b8a81f848fded9c12306733282b2727ecced50032187751166ec8c3, https://api.drand.sh/v2/beacons/evmnet/info
    uint256 public constant GENESIS = 1727521075; // time of round 1
    uint256 public constant PERIOD = 3;
    uint256 private constant KEY_X1 = 0x07e1d1d335df83fa98462005690372c643340060d205306a9aa8106b6bd0b382;
    uint256 private constant KEY_X0 = 0x0557ec32c2ad488e4d4f6008f89a346f18492092ccc0d594610de2732c8b808f;
    uint256 private constant KEY_Y1 = 0x0095685ae3a85ba243747b1b2f426049010f6b73a0cf1d389351d5aaaa1047f6;
    uint256 private constant KEY_Y0 = 0x297d3a4f9749b33eb2d904c9d9ebf17224150ddd7abd7567a9bec6c74480ee0b;

    // The signature of round 1, used to test the network at deployment.
    uint256 private constant FIRST_X = 0x11f812d738a36b2210dc88c2d635ad8039588205f42445d6de09e6530165c346;
    uint256 private constant FIRST_Y = 0x2a23aca348c84badcf8df5321ac24577b7963d5b0d780bc4626baedb45cde373;

    uint256 public constant MIN_DELAY = 10 seconds;
    uint256 public constant MAX_DELAY = 1 hours;

    /// @notice A purchase uses the first round published at least this many seconds after its block time.
    uint256 public immutable delay;

    /// @notice Round => randomness exactly as drand publishes it. Zero = not delivered yet.
    mapping(uint256 => bytes32) public seedOf;

    event RoundDelivered(uint256 indexed round, bytes32 seed);

    error BadDelay();
    error BadSignature();
    error NetworkNotSupported();

    constructor(uint256 delay_) {
        if (delay_ < MIN_DELAY || delay_ > MAX_DELAY) revert BadDelay();
        // Refuse to exist where the precompiles do not accept a real signature or do accept a wrong one.
        if (!_verify(1, FIRST_X, FIRST_Y) || _verify(2, FIRST_X, FIRST_Y)) revert NetworkNotSupported();
        delay = delay_;
    }

    function commit() external view returns (uint256 ticket) {
        // Rounded up: the round must not be published earlier than `delay` from now.
        return (block.timestamp + delay - GENESIS + PERIOD - 1) / PERIOD + 1;
    }

    /// @dev Never Unavailable: drand keeps old signatures, so a late one is still accepted. SmaltaCore has its own
    /// deadline for a refund.
    function read(uint256 ticket) external view returns (Status status, bytes32 seed) {
        seed = seedOf[ticket];
        // slither-disable-next-line incorrect-equality (zero means "not delivered")
        status = seed == 0 ? Status.Pending : Status.Ready;
    }

    /// @notice Delivers the signature of a round. Anyone may call it. Repeating a delivered round does nothing.
    /// @param sigX first 32 bytes of `signature` from the drand API
    /// @param sigY last 32 bytes
    function deliver(uint64 round, uint256 sigX, uint256 sigY) external {
        if (seedOf[round] != 0) return;
        if (!_verify(round, sigX, sigY)) revert BadSignature();
        bytes32 seed = sha256(abi.encode(sigX, sigY));
        seedOf[round] = seed;
        emit RoundDelivered(round, seed);
    }

    /// @notice When drand publishes `round`.
    function timeOf(uint256 round) external pure returns (uint256) {
        return GENESIS + (round - 1) * PERIOD;
    }

    function _verify(uint64 round, uint256 sigX, uint256 sigY) private view returns (bool) {
        BlsBn254.G2 memory key = BlsBn254.G2(KEY_X1, KEY_X0, KEY_Y1, KEY_Y0);
        return BlsBn254.verify(sigX, sigY, key, keccak256(abi.encodePacked(round)));
    }
}
