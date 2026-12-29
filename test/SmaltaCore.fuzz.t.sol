// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {SmaltaCore} from "../src/SmaltaCore.sol";
import {Base} from "./utils/Base.sol";
import {MockSource} from "./utils/Mocks.sol";

contract SmaltaCoreFuzzTest is Base {
    function testFuzz_BuyRevealExit(uint256 count, uint256 salt) public {
        count = bound(count, 1, 100);
        source.setSalt(salt);
        uint256 before = token.balanceOf(alice);
        _get(alice, count);
        assertEq(_held(alice), count);
        _exit(alice);
        core.claimFees();
        assertEq(before - token.balanceOf(alice), token.balanceOf(feeTo));
        assertEq(token.balanceOf(feeTo), count * UNIT * 200 / 10_000);
        assertEq(token.balanceOf(address(core)), 0);
    }

    function testFuzz_TransferMovesExactlyTheMask(uint256 salt, uint128 pick) public {
        source.setSalt(salt);
        _get(alice, 100);
        SmaltaCore.Lot memory l = _lots(alice)[0];
        uint128 part = l.mask & pick;
        vm.assume(part != 0);
        vm.prank(alice);
        core.transferPieces(bob, _one(l.picture, part));
        assertEq(core.pieces(bob, l.picture), part);
        assertEq(core.pieces(alice, l.picture), l.mask & ~part);
    }

    /// @dev Rule 5: whatever happens after the payment, the outcome is the same.
    function testFuzz_LaterActionsDoNotChangeOutcome(uint256 salt, uint256 prefix, uint256 count, uint256 suffix)
        public
    {
        source.setSalt(salt);
        _get(bob, 100);
        _get(carol, 100);
        // Something unsettled may already be in the queue.
        _act(prefix, 3);
        address victim = makeAddr("victim");
        vm.prank(alice);
        uint256 id = core.buyFor(victim, bound(count, 1, 100));
        _next();

        uint256 snap = vm.snapshotState();
        core.settle(id + 1 - core.head());
        bytes32 expected = _handOf(victim);

        vm.revertToState(snap);
        _act(suffix, 8);
        for (uint256 i; i < 17; ++i) {
            _buy(alice, 100); // opens the second wave
        }
        _next();
        core.settle(type(uint256).max);
        assertEq(core.head(), core.tail());
        assertEq(_handOf(victim), expected);
    }

    /// @dev Settling one by one or all at once gives the same result.
    function testFuzz_SettleBatchSizeDoesNotMatter(uint256 salt, uint256 actions) public {
        source.setSalt(salt);
        _get(bob, 100);
        _get(carol, 100);
        _act(actions, 8);
        _next();
        uint256 snap = vm.snapshotState();
        core.settle(type(uint256).max);
        bytes32 expected = keccak256(abi.encode(_handOf(bob), _handOf(carol)));
        vm.revertToState(snap);
        while (core.settle(1) > 0) {}
        assertEq(keccak256(abi.encode(_handOf(bob), _handOf(carol))), expected);
    }

    /// @dev Random mix of purchases, returns and transfers between bob and carol, without settling.
    function _act(uint256 rnd, uint256 n) internal {
        for (uint256 i; i < n; ++i) {
            rnd = uint256(keccak256(abi.encode(rnd)));
            address who = rnd & 1 == 0 ? bob : carol;
            uint256 kind = (rnd >> 8) % 3;
            if (kind == 0) {
                _buy(who, 1 + (rnd >> 16) % 100);
            } else {
                SmaltaCore.Lot[] memory l = _lots(who);
                if (l.length == 0) continue;
                l = _one(l[(rnd >> 32) % l.length].picture, l[(rnd >> 32) % l.length].mask);
                vm.prank(who);
                if (kind == 1) core.redeem(l);
                else core.transferPieces(who == bob ? carol : bob, l);
            }
        }
    }

    function _handOf(address who) internal view returns (bytes32 h) {
        for (uint256 p; p < core.pictures(); ++p) {
            h = keccak256(abi.encode(h, core.pieces(who, p)));
        }
    }
}
