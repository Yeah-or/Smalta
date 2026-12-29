// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IRandomSource} from "../../src/IRandomSource.sol";
import {SmaltaCore} from "../../src/SmaltaCore.sol";
import {CoreHarness, MockSource, MockToken} from "./Mocks.sol";

abstract contract Base is Test {
    uint256 internal constant UNIT = 1000e18;
    uint128 internal constant FULL = (uint128(1) << 100) - 1;

    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");
    address internal carol = makeAddr("carol");
    address internal feeTo = makeAddr("feeTo");
    address internal guardian = makeAddr("guardian");

    MockToken internal token;
    MockSource internal source;
    CoreHarness internal core;

    function setUp() public virtual {
        vm.roll(1000);
        vm.warp(1_800_000_000);
        token = new MockToken();
        source = new MockSource();
        core = new CoreHarness(_config());
        _fund(alice);
        _fund(bob);
        _fund(carol);
    }

    function _config() internal view virtual returns (SmaltaCore.Config memory) {
        return SmaltaCore.Config({
            backing: IERC20(address(token)),
            unit: UNIT,
            pictures: 34,
            waveSize: 17,
            redeemFeeBps: 200,
            feeTo: feeTo,
            guardian: guardian,
            guardDays: 180,
            source: IRandomSource(address(source)),
            earlyWaves: 0,
            earlyDays: 0
        });
    }

    function _fund(address who) internal {
        token.mint(who, 1e12 * UNIT);
        vm.prank(who);
        token.approve(address(core), type(uint256).max);
    }

    function _buy(address who, uint256 count) internal returns (uint256 id) {
        vm.prank(who);
        return core.buy(count);
    }

    /// @dev Buys and reveals everything that is queued.
    function _get(address who, uint256 count) internal {
        _buy(who, count);
        _next();
        core.settle(type(uint256).max);
        assertEq(core.head(), core.tail());
    }

    function _next() internal {
        vm.roll(vm.getBlockNumber() + 1);
    }

    /// @dev Up to 20 lots of `who`, starting from the lowest picture.
    function _lots(address who) internal view returns (SmaltaCore.Lot[] memory lots) {
        uint256 n = core.pictures();
        lots = new SmaltaCore.Lot[](20);
        uint256 k;
        for (uint256 p; p < n && k < 20; ++p) {
            uint128 m = core.pieces(who, p);
            if (m != 0) lots[k++] = SmaltaCore.Lot(uint16(p), m);
        }
        assembly ("memory-safe") {
            mstore(lots, k)
        }
    }

    function _one(uint256 p, uint128 m) internal pure returns (SmaltaCore.Lot[] memory lots) {
        lots = new SmaltaCore.Lot[](1);
        lots[0] = SmaltaCore.Lot(uint16(p), m);
    }

    function _held(address who) internal view returns (uint256 c) {
        for (uint256 p; p < core.pictures(); ++p) {
            c += _count(core.pieces(who, p));
        }
    }

    function _count(uint256 x) internal pure returns (uint256 c) {
        for (; x != 0; x &= x - 1) {
            ++c;
        }
    }

    function _exit(address who) internal {
        for (SmaltaCore.Lot[] memory l = _lots(who); l.length > 0; l = _lots(who)) {
            vm.prank(who);
            core.redeem(l);
        }
    }
}
