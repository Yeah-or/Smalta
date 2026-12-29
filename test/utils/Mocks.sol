// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IRandomSource} from "../../src/IRandomSource.sol";
import {SmaltaCore} from "../../src/SmaltaCore.sol";

contract MockToken is ERC20("Mock", "MOCK") {
    mapping(address => bool) public blocked;

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function setBlocked(address who, bool b) external {
        blocked[who] = b;
    }

    function _update(address from, address to, uint256 v) internal override {
        require(!blocked[to] && !blocked[from], "blocked");
        super._update(from, to, v);
    }
}

/// @dev Burns 1% of every transfer.
contract TaxToken is ERC20("Tax", "TAX") {
    constructor(address to) {
        _mint(to, 1e30);
    }

    function _update(address from, address to, uint256 v) internal override {
        if (from != address(0) && to != address(0)) {
            super._update(from, address(0), v / 100);
            v -= v / 100;
        }
        super._update(from, to, v);
    }
}

/// @dev Calls back into the core in the middle of a transfer.
contract CallbackToken is ERC20("Callback", "CB") {
    address public target;
    bytes public data;
    bytes public result;
    bool public called;

    constructor(address to) {
        _mint(to, 1e30);
    }

    function arm(address t, bytes calldata d) external {
        (target, data, called) = (t, d, false);
    }

    function _update(address from, address to, uint256 v) internal override {
        super._update(from, to, v);
        if (target != address(0) && !called) {
            called = true;
            (bool ok, bytes memory r) = target.call(data);
            require(!ok, "reentered");
            result = r;
        }
    }
}

contract MockSource is IRandomSource {
    enum Mode {
        Auto, // ready from the next block
        Pending,
        Unavailable,
        Broken
    }

    Mode public mode;
    uint256 public salt;

    function setMode(Mode m) external {
        mode = m;
    }

    function setSalt(uint256 s) external {
        salt = s;
    }

    function commit() external view returns (uint256) {
        return block.number;
    }

    function read(uint256 ticket) external view returns (Status, bytes32) {
        require(mode != Mode.Broken, "broken");
        if (mode == Mode.Unavailable) return (Status.Unavailable, 0);
        if (mode == Mode.Pending || block.number <= ticket) return (Status.Pending, 0);
        return (Status.Ready, keccak256(abi.encode(ticket, salt)));
    }
}

contract CoreHarness is SmaltaCore {
    constructor(Config memory c) SmaltaCore(c) {}

    function openList() external view returns (uint16[] memory) {
        return open;
    }

    function pushedPictures() external view returns (uint256) {
        return pushed;
    }

    function returnedLots(uint256 id) external view returns (Lot[] memory) {
        return returned[id];
    }
}
