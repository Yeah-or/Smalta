// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IRandomSource} from "../src/IRandomSource.sol";
import {SmaltaCore} from "../src/SmaltaCore.sol";
import {Base} from "./utils/Base.sol";
import {CallbackToken, CoreHarness, MockSource, TaxToken} from "./utils/Mocks.sol";

contract SmaltaCoreTest is Base {
    // ---------- purchase and reveal ----------

    function test_BuyTakesTokensAndRevealsPieces() public {
        uint256 before = token.balanceOf(alice);
        _buy(alice, 30);
        assertEq(before - token.balanceOf(alice), 30 * UNIT);
        assertEq(core.reserved(), 30);
        assertEq(core.settle(10), 0, "too early");
        _next();
        assertEq(core.settle(10), 1);
        assertEq(_held(alice), 30);
        assertEq(core.issued(), 30);
        assertEq(core.reserved(), 0);
    }

    function test_FirstPurchaseIsDealtInWholeStrips() public {
        _get(alice, 100);
        for (uint256 p; p < 34; ++p) {
            for (uint256 r; r < 10; ++r) {
                uint256 strip = (core.pieces(alice, p) >> (r * 10)) & 1023;
                assertTrue(strip == 0 || strip == 1023);
            }
        }
    }

    function test_BuyForGivesPiecesToRecipient() public {
        uint256 before = token.balanceOf(alice);
        vm.prank(alice);
        core.buyFor(bob, 10);
        _next();
        core.settle(1);
        assertEq(before - token.balanceOf(alice), 10 * UNIT);
        assertEq(_held(bob), 10);
        assertEq(_held(alice), 0);
    }

    function test_BuyRejectsBadInput() public {
        vm.startPrank(alice);
        vm.expectRevert(SmaltaCore.BadCount.selector);
        core.buy(0);
        vm.expectRevert(SmaltaCore.BadCount.selector);
        core.buy(101);
        vm.expectRevert(SmaltaCore.BadRecipient.selector);
        core.buyFor(address(0), 1);
        vm.expectRevert(SmaltaCore.BadRecipient.selector);
        core.buyFor(address(core), 1);
    }

    function test_WholeCollectionCanBeSoldAndNotMore() public {
        for (uint256 i; i < 34; ++i) {
            _buy(alice, 100);
        }
        assertEq(core.openedPictures(), 34);
        vm.expectRevert(SmaltaCore.NotEnough.selector);
        _buy(alice, 1);
        _next();
        core.settle(100);
        for (uint256 p; p < 34; ++p) {
            assertTrue(core.isOriginal(alice, p));
        }
        assertEq(core.openList().length, 0);
        // A returned piece can be bought again.
        vm.prank(alice);
        core.redeem(_one(3, 1));
        _get(bob, 1);
        assertEq(core.pieces(bob, 3), 1);
    }

    function test_SecondWaveOpensOnlyWhenNeeded() public {
        for (uint256 i; i < 17; ++i) {
            _buy(alice, 100);
        }
        assertEq(core.openedPictures(), 17);
        _buy(alice, 1);
        assertEq(core.openedPictures(), 34);
        _next();
        core.settle(17);
        for (uint256 p; p < 17; ++p) {
            assertTrue(core.isOriginal(alice, p), "purchases before the wave use the first wave only");
        }
    }

    // ---------- time limit on waves ----------

    function test_EarlyLimitHoldsThenLifts() public {
        SmaltaCore.Config memory c = _config();
        (c.pictures, c.waveSize, c.earlyWaves, c.earlyDays) = (10, 2, 2, 30);
        core = new CoreHarness(c);
        _fund(alice);
        for (uint256 i; i < 4; ++i) {
            _buy(alice, 100);
        }
        assertEq(core.openedPictures(), 4);
        vm.expectRevert(SmaltaCore.NotEnough.selector);
        _buy(alice, 1);
        vm.warp(core.earlyUntil() - 1);
        vm.expectRevert(SmaltaCore.NotEnough.selector);
        _buy(alice, 1);
        vm.warp(core.earlyUntil());
        _buy(alice, 1);
        assertEq(core.openedPictures(), 6);
    }

    // ---------- refunds ----------

    function test_UnavailableSeedRefundsInFull() public {
        uint256 before = token.balanceOf(alice);
        _buy(alice, 40);
        source.setMode(MockSource.Mode.Unavailable);
        assertEq(core.settle(1), 1);
        assertEq(core.reserved(), 0);
        assertEq(core.refundOf(alice), 40 * UNIT);
        vm.prank(bob); // anyone may push it
        core.claimRefund(alice);
        assertEq(token.balanceOf(alice), before);
        assertEq(token.balanceOf(address(core)), 0);
        vm.expectRevert(SmaltaCore.NothingToClaim.selector);
        core.claimRefund(alice);
    }

    function test_BrokenOrSilentSourceRefundsAfterDeadline() public {
        for (uint256 m = 1; m <= 3; m += 2) {
            source.setMode(MockSource.Mode.Auto);
            _get(bob, 10);
            uint256 t = block.timestamp;
            _buy(alice, 10);
            _next();
            source.setMode(MockSource.Mode(m)); // Pending, then Broken
            vm.warp(t + core.REFUND_AFTER() - 1);
            if (m == 3) vm.expectRevert("broken");
            assertEq(core.settle(1), 0);
            _exit(bob); // holders are never stuck
            vm.warp(t + core.REFUND_AFTER());
            assertEq(core.settle(5), 2);
            assertEq(core.refundOf(alice), 10 * UNIT);
            core.claimRefund(alice);
        }
    }

    function test_ExpiredBacklogClearsInOneCall() public {
        for (uint256 i; i < 20; ++i) {
            _buy(alice, 10);
        }
        source.setMode(MockSource.Mode.Unavailable);
        assertEq(core.settle(100), 20);
        assertEq(core.refundOf(alice), 200 * UNIT);
        source.setMode(MockSource.Mode.Auto);
        _get(bob, 100); // the pool still works
        assertEq(_held(bob), 100);
    }

    function test_RefundGoesToRecipientNotPayer() public {
        vm.prank(alice);
        core.buyFor(bob, 10);
        source.setMode(MockSource.Mode.Unavailable);
        core.settle(1);
        assertEq(core.refundOf(bob), 10 * UNIT);
        assertEq(core.refundOf(alice), 0);
    }

    function test_BlockedRefundReceiverDoesNotBlockTheQueue() public {
        _buy(alice, 10);
        token.setBlocked(alice, true);
        source.setMode(MockSource.Mode.Unavailable);
        assertEq(core.settle(1), 1);
        source.setMode(MockSource.Mode.Auto);
        _get(bob, 10);
    }

    // ---------- exit ----------

    function test_RedeemPaysMinusFee() public {
        _get(alice, 50);
        uint256 before = token.balanceOf(alice);
        _exit(alice);
        assertEq(token.balanceOf(alice) - before, 50 * UNIT * 98 / 100);
        assertEq(core.feesOwed(), 50 * UNIT * 2 / 100);
        core.claimFees();
        assertEq(token.balanceOf(feeTo), 50 * UNIT * 2 / 100);
        assertEq(token.balanceOf(address(core)), 0);
        vm.expectRevert(SmaltaCore.NothingToClaim.selector);
        core.claimFees();
    }

    function test_RedeemWorksWhilePaused() public {
        _get(alice, 50);
        _buy(bob, 10);
        vm.prank(guardian);
        core.setPaused(true);
        vm.expectRevert(SmaltaCore.Paused.selector);
        _buy(alice, 1);
        _exit(alice);
        assertEq(_held(alice), 0);
        _next();
        core.settle(10);
        _exit(bob); // paid before the pause, revealed and redeemed during it
        assertEq(core.issued(), 0);
    }

    function test_BlockedFeeReceiverDoesNotBlockExit() public {
        _get(alice, 50);
        token.setBlocked(feeTo, true);
        _exit(alice);
        assertEq(core.issued(), 0);
    }

    function test_CannotRedeemWhatYouDoNotOwn() public {
        _get(alice, 10);
        SmaltaCore.Lot[] memory l = _lots(alice);
        vm.prank(bob);
        vm.expectRevert(SmaltaCore.NotOwner.selector);
        core.redeem(l);

        vm.startPrank(alice);
        SmaltaCore.Lot[] memory twice = new SmaltaCore.Lot[](2);
        (twice[0], twice[1]) = (l[0], l[0]);
        vm.expectRevert(SmaltaCore.NotOwner.selector);
        core.redeem(twice);
        l[0].mask |= uint128(1) << 100; // outside the picture
        vm.expectRevert(SmaltaCore.NotOwner.selector);
        core.redeem(l);
        vm.expectRevert(SmaltaCore.BadLot.selector);
        core.redeem(_one(0, 0));
        vm.expectRevert(SmaltaCore.BadLot.selector);
        core.redeem(new SmaltaCore.Lot[](0));
        vm.expectRevert(SmaltaCore.BadLot.selector);
        core.redeem(new SmaltaCore.Lot[](21));
    }

    // ---------- transfers and approvals ----------

    function test_TransferMovesPieces() public {
        _get(alice, 100);
        SmaltaCore.Lot[] memory l = _lots(alice);
        vm.prank(alice);
        core.transferPieces(bob, l);
        assertEq(_held(alice), 0);
        assertEq(_held(bob), 100);
    }

    function test_TransferToSelfChangesNothing() public {
        _get(alice, 100);
        SmaltaCore.Lot[] memory l = _lots(alice);
        vm.prank(alice);
        core.transferPieces(alice, l);
        assertEq(_held(alice), 100);
    }

    function test_TransferRejectsBadRecipient() public {
        _get(alice, 10);
        SmaltaCore.Lot[] memory l = _lots(alice);
        vm.startPrank(alice);
        vm.expectRevert(SmaltaCore.BadRecipient.selector);
        core.transferPieces(address(0), l);
        vm.expectRevert(SmaltaCore.BadRecipient.selector);
        core.transferPieces(address(core), l);
    }

    function test_OperatorNeedsApproval() public {
        _get(alice, 10);
        SmaltaCore.Lot[] memory l = _lots(alice);
        vm.prank(bob);
        vm.expectRevert(SmaltaCore.NotApproved.selector);
        core.transferPiecesFrom(alice, bob, l);

        vm.prank(alice);
        core.setApprovalForAll(bob, true);
        vm.prank(carol);
        vm.expectRevert(SmaltaCore.NotApproved.selector);
        core.transferPiecesFrom(alice, carol, l);
        vm.prank(bob);
        core.transferPiecesFrom(alice, carol, l);
        assertEq(_held(carol), 10);

        vm.prank(carol);
        vm.expectRevert(SmaltaCore.NotApproved.selector);
        core.transferPiecesFrom(alice, carol, l);
        vm.prank(alice);
        core.setApprovalForAll(bob, false);
        vm.prank(bob);
        vm.expectRevert(SmaltaCore.NotApproved.selector);
        core.transferPiecesFrom(alice, bob, l);
    }

    function test_OwnerMayUseTransferFrom() public {
        _get(alice, 10);
        SmaltaCore.Lot[] memory l = _lots(alice);
        vm.prank(alice);
        core.transferPiecesFrom(alice, bob, l);
        assertEq(_held(bob), 10);
    }

    // ---------- composition ----------

    function test_MosaicChecks() public {
        for (uint256 i; i < 34; ++i) {
            _buy(alice, 100);
        }
        _next();
        core.settle(100);
        uint128 low = (uint128(1) << 50) - 1;
        SmaltaCore.Lot[] memory l = new SmaltaCore.Lot[](2);
        l[0] = SmaltaCore.Lot(2, low);
        l[1] = SmaltaCore.Lot(5, FULL & ~low);
        assertTrue(core.isMosaic(alice, l));
        assertFalse(core.isMosaic(bob, l), "not the owner");
        l[1].mask = FULL & ~low & ~(uint128(1) << 99);
        assertFalse(core.isMosaic(alice, l), "gap");
        l[1].mask = FULL & ~(low >> 1);
        assertFalse(core.isMosaic(alice, l), "overlap");
        l[1] = SmaltaCore.Lot(2, FULL & ~low);
        assertFalse(core.isMosaic(alice, l), "same picture twice");
        assertFalse(core.isMosaic(alice, _one(2, FULL)), "one picture is an original");
    }

    // ---------- guardian ----------

    function test_GuardianPowersEnd() public {
        vm.expectRevert(SmaltaCore.NotGuardian.selector);
        core.setPaused(true);
        vm.prank(guardian);
        core.setPaused(true);
        vm.warp(core.guardianUntil());
        _buy(alice, 1); // the pause is gone by itself
        vm.prank(guardian);
        vm.expectRevert(SmaltaCore.NotGuardian.selector);
        core.setPaused(true);
    }

    function test_GuardianAndFeeReceiverCannotTakeTokensOrPieces() public {
        _get(alice, 50);
        SmaltaCore.Lot[] memory l = _lots(alice);
        uint256 before = token.balanceOf(address(core));
        address[2] memory who = [guardian, feeTo];
        for (uint256 i; i < 2; ++i) {
            vm.startPrank(who[i]);
            vm.expectRevert(SmaltaCore.NotOwner.selector);
            core.redeem(l);
            vm.expectRevert(SmaltaCore.NotApproved.selector);
            core.transferPiecesFrom(alice, who[i], l);
            vm.expectRevert(SmaltaCore.NothingToClaim.selector);
            core.claimRefund(who[i]);
            vm.expectRevert(SmaltaCore.NothingToClaim.selector);
            core.claimFees();
            vm.stopPrank();
        }
        assertEq(token.balanceOf(address(core)), before);
    }

    // ---------- hostile tokens ----------

    function test_TaxedTokenIsRejected() public {
        TaxToken tax = new TaxToken(alice);
        SmaltaCore.Config memory c = _config();
        c.backing = IERC20(address(tax));
        core = new CoreHarness(c);
        vm.startPrank(alice);
        tax.approve(address(core), type(uint256).max);
        vm.expectRevert(SmaltaCore.TaxedToken.selector);
        core.buy(10);
    }

    function test_ReentrancyIsBlocked() public {
        CallbackToken cb = new CallbackToken(alice);
        SmaltaCore.Config memory c = _config();
        c.backing = IERC20(address(cb));
        core = new CoreHarness(c);
        vm.startPrank(alice);
        cb.approve(address(core), type(uint256).max);
        bytes4 want = ReentrancyGuard.ReentrancyGuardReentrantCall.selector;

        cb.arm(address(core), abi.encodeCall(core.buy, (1)));
        core.buy(10);
        assertEq(bytes4(cb.result()), want);
        _next();
        core.settle(1);
        SmaltaCore.Lot[] memory l = _lots(alice);
        cb.arm(address(core), abi.encodeCall(core.redeem, (l)));
        core.redeem(l);
        assertEq(bytes4(cb.result()), want);
        cb.arm(address(core), abi.encodeCall(core.claimFees, ()));
        core.claimFees();
        assertEq(bytes4(cb.result()), want);
        core.buy(10);
        vm.warp(block.timestamp + 1 days);
        core.settle(5);
        cb.arm(address(core), abi.encodeCall(core.claimRefund, (alice)));
        core.claimRefund(alice);
        assertEq(bytes4(cb.result()), want);
        assertEq(cb.balanceOf(address(core)), 0);
    }

    // ---------- configuration ----------

    function _bad(SmaltaCore.Config memory c) internal {
        vm.expectRevert(SmaltaCore.BadConfig.selector);
        new SmaltaCore(c);
    }

    function test_ConstructorRejectsBadConfig() public {
        SmaltaCore.Config memory c = _config();
        c.backing = IERC20(alice);
        _bad(c);
        c = _config();
        c.source = IRandomSource(alice);
        _bad(c);
        c = _config();
        c.unit = 0;
        _bad(c);
        c = _config();
        c.pictures = 0;
        _bad(c);
        c.pictures = 65536;
        _bad(c);
        c = _config();
        c.waveSize = 0;
        _bad(c);
        c.waveSize = 101;
        _bad(c);
        c = _config();
        c.redeemFeeBps = 501;
        _bad(c);
        c = _config();
        c.feeTo = address(0);
        _bad(c);
        c.feeTo = vm.computeCreateAddress(address(this), vm.getNonce(address(this)));
        _bad(c);
        c = _config();
        c.guardDays = 181;
        _bad(c);
        c = _config();
        (c.earlyWaves, c.earlyDays) = (1, 366);
        _bad(c);
        (c.earlyWaves, c.earlyDays) = (0, 30);
        _bad(c);
    }

    // ---------- gas ----------

    /// @dev The worst purchase to reveal: every free strip in the pool holds a single piece.
    function test_WorstCaseRevealFitsInABlock() public {
        SmaltaCore.Config memory c = _config();
        (c.pictures, c.waveSize) = (100, 100);
        core = new CoreHarness(c);
        _fund(alice);
        _fund(bob);
        for (uint256 i; i < 100; ++i) {
            _buy(alice, 100);
        }
        _next();
        core.settle(100);
        for (uint256 i; i < 5; ++i) {
            SmaltaCore.Lot[] memory l = new SmaltaCore.Lot[](20);
            for (uint256 j; j < 20; ++j) {
                l[j] = SmaltaCore.Lot(uint16(i * 20 + j), 1);
            }
            vm.prank(alice);
            core.redeem(l);
        }
        _buy(bob, 100);
        _next();
        core.settle(5);
        vm.cool(address(core));
        uint256 g = gasleft();
        core.settle(1);
        g -= gasleft();
        emit log_named_uint("worst reveal gas", g);
        assertEq(_held(bob), 100);
        assertLt(g, 15_000_000);
    }
}
