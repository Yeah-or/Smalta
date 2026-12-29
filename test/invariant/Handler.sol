// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {SmaltaCore} from "../../src/SmaltaCore.sol";
import {CoreHarness, MockSource, MockToken} from "../utils/Mocks.sol";

/// @dev Only makes calls that must succeed. With fail_on_revert a blocked exit fails the run by itself.
contract Handler is Test {
    CoreHarness public core;
    MockToken public token;
    MockSource public source;
    address public guardian;
    address[] public actors;
    uint256 public immutable start;

    mapping(bytes32 => uint256) public calls;

    constructor(CoreHarness c, MockToken t, MockSource s, address g, address[] memory a) {
        (core, token, source, guardian, actors) = (c, t, s, g, a);
        start = 1e12 * c.unit();
        for (uint256 i; i < a.length; ++i) {
            t.mint(a[i], start);
            vm.prank(a[i]);
            t.approve(address(c), type(uint256).max);
        }
    }

    function actorCount() external view returns (uint256) {
        return actors.length;
    }

    function buy(uint256 who, uint256 to, uint256 count) external {
        if (core.depositsPaused() && block.timestamp < core.guardianUntil()) return;
        uint256 limit = block.timestamp < core.earlyUntil() ? core.earlyPictures() : core.pictures();
        uint256 room = core.inPool() + (limit - core.openedPictures()) * 100 - core.reserved();
        if (room == 0) return;
        count = bound(count, 1, room < 100 ? room : 100);
        vm.prank(_actor(who));
        core.buyFor(_actor(to), count);
        ++calls["buy"];
    }

    function settle(uint256 max, uint256 blocks) external {
        vm.roll(vm.getBlockNumber() + bound(blocks, 0, 3));
        if (source.mode() == MockSource.Mode.Broken) return;
        calls["settled"] += core.settle(bound(max, 1, 10));
    }

    function redeem(uint256 who, uint256 pick, uint256 rnd) external {
        address a = _actor(who);
        SmaltaCore.Lot[] memory l = _some(a, pick, rnd);
        if (l.length == 0) return;
        uint256 before = token.balanceOf(a);
        vm.prank(a);
        core.redeem(l);
        uint256 gross = _pieces(l) * core.unit();
        assertEq(token.balanceOf(a) - before, gross - gross * core.redeemFeeBps() / 10_000);
        ++calls["redeem"];
    }

    function transfer(uint256 who, uint256 to, uint256 via, uint256 pick, uint256 rnd) external {
        address a = _actor(who);
        address op = _actor(via);
        SmaltaCore.Lot[] memory l = _some(a, pick, rnd);
        if (l.length == 0) return;
        vm.prank(a);
        core.setApprovalForAll(op, true);
        vm.prank(op);
        core.transferPiecesFrom(a, _actor(to), l);
        ++calls["transfer"];
    }

    function claim(uint256 who) external {
        address a = _actor(who);
        if (core.refundOf(a) > 0) {
            core.claimRefund(a);
            ++calls["refund"];
        }
        if (core.feesOwed() > 0) core.claimFees();
    }

    function setMode(uint256 m) external {
        // Mostly healthy, otherwise pending, unavailable or broken.
        m = m % 8;
        source.setMode(MockSource.Mode(m < 4 ? m : 0));
    }

    function pause(bool p) external {
        if (block.timestamp >= core.guardianUntil()) return;
        vm.prank(guardian);
        core.setPaused(p);
    }

    function wait_(uint256 secs) external {
        vm.warp(block.timestamp + bound(secs, 1, 2 days));
        // After the deadline even a broken source must let the queue head through.
        uint256 h = core.head();
        if (h == core.tail()) return;
        (, uint40 time,,, bool isReturn,) = core.queue(h);
        if (!isReturn && block.timestamp >= time + core.REFUND_AFTER()) assertEq(core.settle(1), 1);
    }

    function _actor(uint256 i) internal view returns (address) {
        return actors[i % actors.length];
    }

    /// @dev A random part of what `a` holds, up to 20 lots.
    function _some(address a, uint256 pick, uint256 rnd) internal view returns (SmaltaCore.Lot[] memory l) {
        l = new SmaltaCore.Lot[](20);
        uint256 k;
        uint256 n = core.pictures();
        bool whole = pick % 3 == 0;
        for (uint256 i; i < n && k < 20; ++i) {
            uint256 p = (pick % n + i) % n;
            uint128 m = core.pieces(a, p);
            if (!whole) m &= uint128(uint256(keccak256(abi.encode(rnd, p))));
            if (m != 0) l[k++] = SmaltaCore.Lot(uint16(p), m);
        }
        assembly ("memory-safe") {
            mstore(l, k)
        }
    }

    function _pieces(SmaltaCore.Lot[] memory l) internal pure returns (uint256 c) {
        for (uint256 i; i < l.length; ++i) {
            for (uint256 x = l[i].mask; x != 0; x &= x - 1) {
                ++c;
            }
        }
    }
}
