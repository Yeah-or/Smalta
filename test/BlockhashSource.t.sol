// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {IRandomSource} from "../src/IRandomSource.sol";
import {BlockhashSource} from "../src/random/BlockhashSource.sol";

contract BlockhashSourceTest is Test {
    BlockhashSource internal s;

    function setUp() public {
        vm.roll(1000);
        vm.setBlockhash(999, keccak256("999"));
        s = new BlockhashSource(2);
    }

    function _read(uint256 t) internal view returns (uint256 status, bytes32 seed) {
        IRandomSource.Status st;
        (st, seed) = s.read(t);
        status = uint256(st);
    }

    function test_SeedAppearsAfterTheTargetBlockAndExpires() public {
        uint256 t = s.commit();
        assertEq(t, 1002);
        for (uint256 b = 1000; b <= 1002; ++b) {
            vm.roll(b);
            (uint256 early,) = _read(t);
            assertEq(early, uint256(IRandomSource.Status.Pending));
        }
        vm.roll(1003);
        vm.setBlockhash(1002, keccak256("seed"));
        (uint256 st, bytes32 seed) = _read(t);
        assertEq(st, uint256(IRandomSource.Status.Ready));
        assertEq(seed, keccak256("seed"));
        vm.roll(1002 + 256);
        (st,) = _read(t);
        assertEq(st, uint256(IRandomSource.Status.Ready));
        vm.roll(1002 + 257);
        (st,) = _read(t);
        assertEq(st, uint256(IRandomSource.Status.Unavailable));
    }

    function test_RejectsBadDelay() public {
        vm.expectRevert(BlockhashSource.BadDelay.selector);
        new BlockhashSource(0);
        vm.expectRevert(BlockhashSource.BadDelay.selector);
        new BlockhashSource(201);
    }

    function test_RefusesNetworksWithoutBlockhash() public {
        vm.setBlockhash(999, 0);
        vm.expectRevert(BlockhashSource.BlockhashNotSupported.selector);
        new BlockhashSource(2);
    }
}
