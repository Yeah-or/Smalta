// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {IRandomSource} from "../src/IRandomSource.sol";
import {SmaltaCore} from "../src/SmaltaCore.sol";
import {BlsBn254} from "../src/random/BlsBn254.sol";
import {DrandSource} from "../src/random/DrandSource.sol";
import {Base} from "./utils/Base.sol";
import {CoreHarness} from "./utils/Mocks.sol";

/// @dev The fixture holds real rounds of the drand beacon `evmnet`, downloaded from api.drand.sh.
contract DrandSourceTest is Base {
    uint256 internal constant DELAY = 15;

    DrandSource internal s;
    uint256[] internal rounds;
    uint256[] internal xs;
    uint256[] internal ys;
    bytes32[] internal randomness;

    function setUp() public override {
        super.setUp();
        string memory json = vm.readFile("test/fixtures/drand-evmnet.json");
        rounds = vm.parseJsonUintArray(json, ".rounds");
        xs = vm.parseJsonUintArray(json, ".x");
        ys = vm.parseJsonUintArray(json, ".y");
        randomness = vm.parseJsonBytes32Array(json, ".randomness");
        assertEq(rounds.length, 40);
        s = new DrandSource(DELAY);

        SmaltaCore.Config memory c = _config();
        c.source = s;
        core = new CoreHarness(c);
        _fund(alice);
        _fund(bob);
    }

    function _deliver(uint256 i) internal {
        s.deliver(uint64(rounds[i]), xs[i], ys[i]);
    }

    function _status(uint256 round) internal view returns (IRandomSource.Status st) {
        (st,) = s.read(round);
    }

    /// @dev Moves to a moment when a purchase gets the round of fixture `i`.
    function _warpTo(uint256 i) internal {
        vm.warp(s.timeOf(rounds[i]) - DELAY);
        assertEq(s.commit(), rounds[i]);
    }

    // ---------- signatures ----------

    function test_AcceptsEveryRealRoundAndMatchesPublishedRandomness() public {
        for (uint256 i; i < rounds.length; ++i) {
            assertEq(uint256(_status(rounds[i])), uint256(IRandomSource.Status.Pending));
            _deliver(i);
            (IRandomSource.Status st, bytes32 seed) = s.read(rounds[i]);
            assertEq(uint256(st), uint256(IRandomSource.Status.Ready));
            assertEq(seed, randomness[i]);
        }
    }

    function test_RejectsForgedSignatures() public {
        uint64 r = uint64(rounds[0]);
        uint256[2][8] memory bad = [
            [xs[1], ys[1]], // another round
            [xs[0], BlsBn254.P - ys[0]], // negated
            [xs[0], ys[0] + 1], // not on the curve
            [xs[0] + BlsBn254.P, ys[0]], // the same point written differently
            [xs[0], ys[0] + BlsBn254.P],
            [ys[0], xs[0]], // swapped
            [uint256(0), 0], // infinity
            [uint256(1), 2] // generator
        ];
        for (uint256 i; i < bad.length; ++i) {
            // An invalid point makes the precompile burn all the gas it is given.
            vm.expectRevert(DrandSource.BadSignature.selector);
            s.deliver{gas: 1_000_000}(r, bad[i][0], bad[i][1]);
        }
        assertEq(s.seedOf(r), 0);
    }

    function testFuzz_SignatureFitsOnlyItsOwnRound(uint64 round, uint256 i) public {
        i = bound(i, 0, rounds.length - 1);
        vm.assume(round != rounds[i]);
        vm.expectRevert(DrandSource.BadSignature.selector);
        s.deliver(round, xs[i], ys[i]);
    }

    function test_DeliveredRoundCannotChange() public {
        _deliver(0);
        bytes32 seed = s.seedOf(rounds[0]);
        _deliver(0);
        s.deliver(uint64(rounds[0]), 1, 2); // ignored
        assertEq(s.seedOf(rounds[0]), seed);
    }

    /// @dev Every result is on the curve and has the parity of its input, for ordinary and exceptional inputs.
    function testFuzz_MapToPoint(uint256 u) public view {
        _checkMap(u % BlsBn254.P);
    }

    function test_MapToPointEdgeCases() public view {
        _checkMap(0);
        _checkMap(1);
        _checkMap(BlsBn254.P - 1);
        // 4 * u^2 == 1: the inverse of zero is needed
        _checkMap((BlsBn254.P + 1) / 2);
        _checkMap((BlsBn254.P - 1) / 2);
    }

    function _checkMap(uint256 u) internal view {
        (uint256 x, uint256 y) = BlsBn254.mapToPoint(u);
        uint256 p = BlsBn254.P;
        assertTrue(x < p && y < p);
        assertEq(mulmod(y, y, p), addmod(mulmod(mulmod(x, x, p), x, p), 3, p));
        assertEq(y % 2, u % 2);
    }

    // ---------- choice of the round ----------

    function testFuzz_RoundIsNeverPublishedBeforeTheDelay(uint256 time, uint256 delay) public {
        time = bound(time, s.GENESIS(), 1 << 40);
        delay = bound(delay, s.MIN_DELAY(), s.MAX_DELAY());
        DrandSource d = new DrandSource(delay);
        vm.warp(time);
        uint256 published = d.timeOf(d.commit());
        assertGe(published, time + delay);
        assertLt(published, time + delay + d.PERIOD());
    }

    function test_ClockMatchesDrand() public view {
        // drand itself served round 23667024 as the latest one at 1798522144..1798522148
        assertEq(s.timeOf(23667024), 1798522144);
        assertEq(s.timeOf(1), s.GENESIS());
    }

    // ---------- deployment ----------

    function test_RejectsBadDelay() public {
        vm.expectRevert(DrandSource.BadDelay.selector);
        new DrandSource(9);
        vm.expectRevert(DrandSource.BadDelay.selector);
        new DrandSource(1 hours + 1);
        new DrandSource(10);
        new DrandSource(1 hours);
    }

    function test_RefusesNetworksWithBrokenPairing() public {
        bytes[3] memory answers = [abi.encode(0), abi.encode(1), bytes("")]; // never valid, always valid, missing
        for (uint256 i; i < 3; ++i) {
            vm.mockCall(address(8), bytes(""), answers[i]);
            vm.expectRevert(DrandSource.NetworkNotSupported.selector);
            new DrandSource(DELAY);
            vm.clearMockedCalls();
        }
    }

    function test_RefusesNetworksWithoutOtherPrecompiles() public {
        for (uint160 a = 5; a <= 6; ++a) {
            vm.mockCall(address(a), bytes(""), bytes(""));
            vm.expectRevert(BlsBn254.PrecompileFailed.selector);
            new DrandSource(DELAY);
            vm.clearMockedCalls();
        }
    }

    // ---------- together with the core ----------

    function test_PurchaseIsDealtFromItsRound() public {
        _warpTo(20);
        _buy(alice, 100);
        core.settle(10);
        assertEq(core.head(), 0);
        _deliver(19); // the previous round does not help
        core.settle(10);
        assertEq(core.head(), 0);
        _deliver(20);
        core.settle(10);
        assertEq(core.head(), 1);
        assertEq(_held(alice), 100);
    }

    function test_ResultDoesNotDependOnWhenItIsDelivered() public {
        _warpTo(20);
        _buy(alice, 100);
        uint256 snap = vm.snapshotState();
        vm.warp(block.timestamp + DELAY);
        _deliver(20);
        core.settle(1);
        bytes32 first = _hand(alice);
        vm.revertToState(snap);

        // The bot was down for almost a day.
        vm.warp(block.timestamp + 1 days - 1);
        vm.roll(vm.getBlockNumber() + 150_000);
        _deliver(20);
        core.settle(1);
        assertEq(_hand(alice), first);
        assertEq(_held(alice), 100);
    }

    function test_RefundWhenNobodyDelivers() public {
        _warpTo(20);
        _buy(alice, 100);
        vm.warp(block.timestamp + 1 days);
        core.settle(1);
        assertEq(core.refundOf(alice), 100 * UNIT);
        assertEq(core.reserved(), 0);
    }

    function test_PurchasesInOneRoundGetDifferentPieces() public {
        _warpTo(20);
        _buy(alice, 100);
        _buy(bob, 100);
        _deliver(20);
        core.settle(2);
        assertEq(_held(alice), 100);
        assertEq(_held(bob), 100);
        assertNotEq(_hand(alice), _hand(bob));
    }

    function _hand(address who) internal view returns (bytes32 h) {
        for (uint256 p; p < core.pictures(); ++p) {
            h = keccak256(abi.encode(h, core.pieces(who, p)));
        }
    }

    function test_GasDeliver() public {
        uint256 most;
        for (uint256 i; i < rounds.length; ++i) {
            uint256 g = gasleft();
            _deliver(i);
            g -= gasleft();
            if (g > most) most = g;
        }
        assertLt(most, 250_000);
        emit log_named_uint("deliver, most", most);
    }
}
