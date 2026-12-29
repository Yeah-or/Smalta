// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

/// @title IRandomSource
/// @notice Randomness behind a collection, fixed when the collection is created.
/// @dev `commit` must return a ticket whose seed nobody can know yet. `read` must keep returning the same seed for a
/// ticket for as long as it reports Ready. A source is trusted for fairness only: whatever it does, it cannot take
/// tokens from SmaltaCore, and purchases it fails to answer are refunded.
interface IRandomSource {
    enum Status {
        Pending, // not known yet, ask again later
        Ready, // the seed is final
        Unavailable // the seed will never be known
    }

    function commit() external returns (uint256 ticket);

    function read(uint256 ticket) external view returns (Status status, bytes32 seed);
}
