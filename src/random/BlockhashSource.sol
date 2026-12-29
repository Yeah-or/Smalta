// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {IRandomSource} from "../IRandomSource.sol";

/// @title BlockhashSource
/// @notice Uses the hash of a future block. The ticket is that block's number.
/// @dev Only for networks where BLOCKHASH works. A block producer can influence the hash, so expensive collections
/// need a stronger source. A seed is readable for 256 blocks, then the ticket becomes Unavailable.
contract BlockhashSource is IRandomSource {
    uint256 public constant MAX_DELAY = 200;

    /// @notice How many blocks after the commit the seed block is.
    uint256 public immutable delay;

    error BadDelay();
    error BlockhashNotSupported();

    constructor(uint256 delay_) {
        if (delay_ == 0 || delay_ > MAX_DELAY) revert BadDelay();
        // Some EVM networks return zero for every block. Refuse to exist there.
        // slither-disable-next-line incorrect-equality
        if (blockhash(block.number - 1) == 0) revert BlockhashNotSupported();
        delay = delay_;
    }

    function commit() external view returns (uint256 ticket) {
        return block.number + delay;
    }

    function read(uint256 ticket) external view returns (Status status, bytes32 seed) {
        if (block.number <= ticket) return (Status.Pending, 0);
        seed = blockhash(ticket);
        status = seed == 0 ? Status.Unavailable : Status.Ready;
    }
}
