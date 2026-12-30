// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

/// @title BlsBn254
/// @notice Checks BLS signatures of the scheme `bls-bn254-unchained-on-g1` used by the drand beacon `evmnet`:
/// signatures on G1, public keys on G2, messages hashed to G1 as in RFC 9380 (expand_message_xmd with Keccak-256,
/// Shallue-van de Woestijne map).
/// @dev Every curve operation is done by the standard precompiles 0x05, 0x06 and 0x08. A missing precompile returns
/// empty data, which is treated as a failure.
library BlsBn254 {
    /// @dev Coordinates in the order of the pairing precompile: the imaginary part first.
    struct G2 {
        uint256 x1;
        uint256 x0;
        uint256 y1;
        uint256 y0;
    }

    /// @notice Order of the base field. p % 4 == 3, so a square root is a power of (p + 1) / 4.
    uint256 internal constant P = 0x30644e72e131a029b85045b68181585d97816a916871ca8d3c208c16d87cfd47;
    bytes internal constant DST = "BLS_SIG_BN254G1_XMD:KECCAK-256_SVDW_RO_NUL_";

    // Constants of the map for y^2 = x^3 + 3 and Z = 1, RFC 9380 section 6.6.1.
    uint256 private constant C1 = 4; // g(Z)
    uint256 private constant C2 = (P - 1) / 2; // -Z / 2
    uint256 private constant C3 = 0x16789af3a83522eb353c98fc6b36d713d5d8d1cc5dffffffa; // sqrt(-3 * g(Z) * Z^2), even
    uint256 private constant C4 = 0x10216f7ba065e00de81ac1e7808072c9dd2b2385cd7b438469602eb24829a9bd; // -4 * g(Z) / 3

    // The G2 generator, negated.
    uint256 private constant NEG_G2_X1 = 0x198e9393920d483a7260bfb731fb5d25f1aa493335a9e71297e485b7aef312c2;
    uint256 private constant NEG_G2_X0 = 0x1800deef121f1e76426a00665e5c4479674322d4f75edadd46debd5cd992f6ed;
    uint256 private constant NEG_G2_Y1 = 0x275dc4a288d1afb3cbb1ac09187524c7db36395df7be3b99e673b13a075a65ec;
    uint256 private constant NEG_G2_Y0 = 0x1d9befcd05a5323e6da4d435f3b617cdb3af83285c2df711ef39c01571827f9d;

    error PrecompileFailed();

    /// @notice True if `sigX, sigY` is the signature of `message` under `key`.
    /// @dev The pairing precompile rejects coordinates that are not below P or not on the curve (EIP-197), so a
    /// message has exactly one valid signature.
    function verify(uint256 sigX, uint256 sigY, G2 memory key, bytes32 message) internal view returns (bool) {
        uint256[12] memory input;
        (input[0], input[1]) = (sigX, sigY);
        (input[2], input[3], input[4], input[5]) = (NEG_G2_X1, NEG_G2_X0, NEG_G2_Y1, NEG_G2_Y0);
        (input[6], input[7]) = hashToPoint(message);
        (input[8], input[9], input[10], input[11]) = (key.x1, key.x0, key.y1, key.y0);
        // slither-disable-next-line low-level-calls (a precompile has no interface)
        (bool ok, bytes memory out) = address(8).staticcall(abi.encode(input));
        return ok && out.length == 32 && abi.decode(out, (uint256)) == 1;
    }

    /// @dev hash_to_curve, RFC 9380 section 3.
    function hashToPoint(bytes32 message) internal view returns (uint256 x, uint256 y) {
        (uint256 u0, uint256 u1) = hashToField(message);
        (uint256 x0, uint256 y0) = mapToPoint(u0);
        (uint256 x1, uint256 y1) = mapToPoint(u1);
        // slither-disable-next-line low-level-calls (a precompile has no interface)
        (bool ok, bytes memory out) = address(6).staticcall(abi.encode(x0, y0, x1, y1));
        if (!ok || out.length != 64) revert PrecompileFailed();
        return abi.decode(out, (uint256, uint256));
    }

    /// @dev hash_to_field with 96 bytes from expand_message_xmd, RFC 9380 sections 5.2 and 5.3.1.
    /// 48 bytes per element: u0 = b1 | first half of b2, u1 = second half of b2 | b3.
    function hashToField(bytes32 message) internal pure returns (uint256 u0, uint256 u1) {
        bytes memory dst = abi.encodePacked(DST, uint8(DST.length));
        // 136 zero bytes (one Keccak block), the message, the output length as uint16 and a zero byte
        bytes32 b0 = keccak256(abi.encodePacked(new bytes(136), message, uint16(96), uint8(0), dst));
        bytes32 b1 = keccak256(abi.encodePacked(b0, uint8(1), dst));
        bytes32 b2 = keccak256(abi.encodePacked(b0 ^ b1, uint8(2), dst));
        bytes32 b3 = keccak256(abi.encodePacked(b0 ^ b2, uint8(3), dst));
        u0 = addmod(mulmod(uint256(b1), 1 << 128, P), uint256(b2) >> 128, P);
        u1 = addmod(mulmod(uint128(uint256(b2)), addmod(type(uint256).max, 1, P), P), uint256(b3), P);
    }

    /// @dev map_to_curve, RFC 9380 section 6.6.1. `u` must be below P.
    function mapToPoint(uint256 u) internal view returns (uint256 x, uint256 y) {
        uint256 t1 = mulmod(mulmod(u, u, P), C1, P);
        uint256 t2 = addmod(1, t1, P);
        t1 = addmod(1, P - t1, P);
        uint256 t3 = _pow(mulmod(t1, t2, P), P - 2); // the inverse, and zero for zero as the RFC requires
        uint256 t4 = mulmod(mulmod(mulmod(u, t1, P), t3, P), C3, P);

        bool square;
        x = addmod(C2, P - t4, P);
        (y, square) = _solve(x);
        if (!square) {
            x = addmod(C2, t4, P);
            (y, square) = _solve(x);
        }
        if (!square) {
            uint256 t5 = mulmod(mulmod(t2, t2, P), t3, P);
            x = addmod(1, mulmod(C4, mulmod(t5, t5, P), P), P);
            (y, square) = _solve(x);
            // One of the three candidates is always on the curve, so this means a broken precompile.
            if (!square) revert PrecompileFailed();
        }
        if (u % 2 != y % 2) y = P - y;
    }

    /// @dev y with y^2 = x^3 + 3, if there is one.
    function _solve(uint256 x) private view returns (uint256 y, bool square) {
        uint256 g = addmod(mulmod(mulmod(x, x, P), x, P), 3, P);
        y = _pow(g, (P + 1) / 4);
        square = mulmod(y, y, P) == g;
    }

    function _pow(uint256 base, uint256 exponent) private view returns (uint256) {
        // slither-disable-next-line low-level-calls (a precompile has no interface)
        (bool ok, bytes memory out) = address(5).staticcall(abi.encode(32, 32, 32, base, exponent, P));
        if (!ok || out.length != 32) revert PrecompileFailed();
        return abi.decode(out, (uint256));
    }
}
