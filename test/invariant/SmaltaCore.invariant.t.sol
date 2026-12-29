// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {SmaltaCore} from "../../src/SmaltaCore.sol";
import {Base} from "../utils/Base.sol";
import {MockSource} from "../utils/Mocks.sol";
import {Handler} from "./Handler.sol";

contract SmaltaCoreInvariantTest is Base {
    Handler internal h;
    address[] internal actors;

    function _config() internal view override returns (SmaltaCore.Config memory c) {
        c = super._config();
        c.unit = 1009; // small and prime, so fee rounding is exercised
        (c.pictures, c.waveSize, c.earlyWaves, c.earlyDays) = (7, 3, 1, 5);
    }

    function setUp() public override {
        super.setUp();
        actors = [makeAddr("a0"), makeAddr("a1"), makeAddr("a2"), makeAddr("a3")];
        h = new Handler(core, token, source, guardian, actors);
        targetContract(address(h));
    }

    /// @dev Rules 1, 4 and 6: every token is owed to somebody, exactly.
    function invariant_BalanceEqualsDebt() public view {
        uint256 held;
        uint256 refunds;
        for (uint256 i; i < actors.length; ++i) {
            held += _held(actors[i]);
            refunds += core.refundOf(actors[i]);
        }
        assertEq(core.issued(), held);
        assertEq(core.refundsOwed(), refunds);
        uint256 waiting;
        for (uint256 id = core.head(); id < core.tail(); ++id) {
            (,, uint16 count,, bool isReturn,) = core.queue(id);
            if (!isReturn) waiting += count;
        }
        assertEq(core.reserved(), waiting);
        assertEq(token.balanceOf(address(core)), (held + waiting) * core.unit() + refunds + core.feesOwed());
    }

    /// @dev Rule 2: every piece is in exactly one place.
    function invariant_EveryPieceHasOnePlace() public view {
        uint256 n = core.pictures();
        uint128[] memory out = new uint128[](n);
        for (uint256 i; i < actors.length; ++i) {
            for (uint256 p; p < n; ++p) {
                uint128 m = core.pieces(actors[i], p);
                assertEq(out[p] & m, 0, "two owners");
                out[p] |= m;
            }
        }
        for (uint256 id = core.head(); id < core.tail(); ++id) {
            SmaltaCore.Lot[] memory l = core.returnedLots(id);
            for (uint256 i; i < l.length; ++i) {
                assertEq(out[l[i].picture] & l[i].mask, 0, "owned and returned");
                out[l[i].picture] |= l[i].mask;
            }
        }
        for (uint256 p; p < n; ++p) {
            assertEq(core.taken(p), out[p], "pool mismatch");
        }
    }

    /// @dev The list of open pictures is exactly the pushed pictures with something left, without repeats.
    function invariant_OpenListMatchesPool() public view {
        uint16[] memory list = core.openList();
        uint256 seen;
        for (uint256 i; i < list.length; ++i) {
            assertEq(seen & (1 << list[i]), 0, "repeat");
            seen |= 1 << list[i];
        }
        for (uint256 p; p < core.pictures(); ++p) {
            assertEq(seen & (1 << p) != 0, p < core.pushedPictures() && core.taken(p) != FULL);
        }
    }

    function invariant_PoolCoversPaidPieces() public view {
        assertEq(core.inPool(), core.openedPictures() * 100 - core.issued());
        assertGe(core.inPool(), core.reserved());
        if (block.timestamp < core.earlyUntil()) assertLe(core.openedPictures(), core.earlyPictures());
    }

    /// @dev Rule 3: at any moment, with the source broken and purchases paused, everybody gets out and nothing is left.
    function afterInvariant() public {
        source.setMode(MockSource.Mode.Broken);
        if (block.timestamp < core.guardianUntil()) {
            vm.prank(guardian);
            core.setPaused(true);
        }
        for (uint256 i; i < actors.length; ++i) {
            _exit(actors[i]);
        }
        vm.warp(block.timestamp + core.REFUND_AFTER());
        core.settle(type(uint256).max);
        assertEq(core.head(), core.tail());
        uint256 total = token.balanceOf(feeTo) + core.feesOwed();
        if (core.feesOwed() > 0) core.claimFees();
        for (uint256 i; i < actors.length; ++i) {
            if (core.refundOf(actors[i]) > 0) core.claimRefund(actors[i]);
            total += token.balanceOf(actors[i]);
        }
        assertEq(token.balanceOf(address(core)), 0, "leftover");
        assertEq(total, h.start() * actors.length);
    }
}
