// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @title Signature Verifier
/// @notice Verifies ECDSA signatures over typed payloads and tracks a nonce per signer.
/// @dev Self-contained: no imports, no external libraries. Recovery uses the
///      precompile at address 1 and only accepts canonical low-s signatures.
contract SignatureVerifier {
    /// @notice Upper bound of the accepted s range, half of the secp256k1 order.
    uint256 internal constant SECP256K1_HALF_N =
        0x7FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF5D576E7357A4501DDFE92F46681B20A0;

    /// @notice Domain descriptor folded into every digest produced here.
    struct Domain {
        string name;
        string version;
        uint256 chainId;
        address verifyingContract;
    }

    /// @notice Typed payload accepted by {consume} and {verifyAuthorization}.
    struct Authorization {
        address signer;
        bytes32 payloadHash;
        uint256 nonce;
        uint256 deadline;
    }

    /// @notice Emitted when an authorisation is accepted and its nonce burned.
    event AuthorizationConsumed(
        address indexed signer,
        uint256 indexed nonce,
        bytes32 payloadHash
    );

    /// @notice Emitted when the anchor signer is rotated.
    event AnchorUpdated(address indexed previousAnchor, address indexed newAnchor);

    /// @notice Raised when a signature does not match the declared signer.
    error InvalidSignature(address expected, address recovered);

    /// @notice Raised when v is outside the accepted set {27, 28}.
    error InvalidRecoveryId(uint8 v);

    /// @notice Raised when s sits in the upper half of the curve order.
    error MalleableSignature(bytes32 s);

    /// @notice Raised when a nonce has already been burned for the signer.
    error NonceAlreadyUsed(address signer, uint256 nonce);

    /// @notice Raised when the authorisation deadline has passed.
    error ExpiredAuthorization(uint256 deadline, uint256 blockTimestamp);

    /// @notice Raised when a required address argument is zero.
    error ZeroAddress();

    /// @notice Raised when batch inputs have mismatched lengths.
    error LengthMismatch(uint256 expected, uint256 actual);

    /// @notice Raised when the domain descriptor is missing a name or version.
    error IncompleteDomain();

    /// @notice Raised when the caller is not the current anchor.
    error NotAnchor(address caller);

    bytes32 internal constant DOMAIN_TYPEHASH = keccak256(
        "EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"
    );

    bytes32 internal constant AUTHORIZATION_TYPEHASH = keccak256(
        "Authorization(address signer,bytes32 payloadHash,uint256 nonce,uint256 deadline)"
    );

    /// @notice Account whose signatures {verify} accepts by default.
    address public anchor;

    /// @notice Domain separator computed once at deployment time.
    bytes32 public immutable domainSeparator;

    mapping(address => mapping(uint256 => bool)) private _usedNonces;
    mapping(address => uint256) private _nonceFloor;

    /// @notice Deploys the verifier and pins the domain separator.
    /// @param domain Domain descriptor, name and version must be non-empty.
    /// @param anchor_ Initial anchor signer, must be non-zero.
    constructor(Domain memory domain, address anchor_) {
        if (anchor_ == address(0)) revert ZeroAddress();
        if (bytes(domain.name).length == 0 || bytes(domain.version).length == 0) {
            revert IncompleteDomain();
        }
        anchor = anchor_;
        domainSeparator = keccak256(
            abi.encode(
                DOMAIN_TYPEHASH,
                keccak256(bytes(domain.name)),
                keccak256(bytes(domain.version)),
                domain.chainId,
                domain.verifyingContract
            )
        );
        emit AnchorUpdated(address(0), anchor_);
    }

    /// @notice Rotates the anchor signer. Only the current anchor may call this.
    /// @param newAnchor Replacement signer, must be non-zero.
    function setAnchor(address newAnchor) external {
        if (msg.sender != anchor) revert NotAnchor(msg.sender);
        if (newAnchor == address(0)) revert ZeroAddress();
        emit AnchorUpdated(anchor, newAnchor);
        anchor = newAnchor;
    }

    /// @notice Strict recovery of the account that produced a signature.
    /// @dev Reverts on non-canonical v or high s instead of returning zero.
    /// @param hash Digest that was signed.
    /// @param v Recovery id, either 27 or 28.
    /// @param r First half of the signature.
    /// @param s Second half of the signature.
    /// @return signer Recovered account, never the zero address.
    function recover(bytes32 hash, uint8 v, bytes32 r, bytes32 s)
        public
        pure
        returns (address signer)
    {
        if (v != 27 && v != 28) revert InvalidRecoveryId(v);
        if (uint256(s) > SECP256K1_HALF_N) revert MalleableSignature(s);
        signer = ecrecover(hash, v, r, s);
        if (signer == address(0)) revert InvalidSignature(address(0), signer);
    }

    /// @notice Checks a signature against the current anchor signer.
    /// @param hash Digest that was signed.
    /// @param v Recovery id.
    /// @param r First half of the signature.
    /// @param s Second half of the signature.
    /// @return True when the recovery equals the anchor.
    function verify(bytes32 hash, uint8 v, bytes32 r, bytes32 s) public view returns (bool) {
        return verifyFor(anchor, hash, v, r, s);
    }

    /// @notice Checks a signature against an explicit account without reverting.
    /// @dev Malformed input returns false so callers can branch cheaply.
    /// @param expected Account expected to have signed the digest.
    /// @param hash Digest that was signed.
    /// @param v Recovery id.
    /// @param r First half of the signature.
    /// @param s Second half of the signature.
    /// @return True when the recovery equals the expected account.
    function verifyFor(address expected, bytes32 hash, uint8 v, bytes32 r, bytes32 s)
        public
        view
        returns (bool)
    {
        if (expected == address(0)) return false;
        if (v != 27 && v != 28) return false;
        if (uint256(s) > SECP256K1_HALF_N) return false;
        return ecrecover(hash, v, r, s) == expected;
    }

    /// @notice Domain bound digest of an authorisation.
    /// @param authorization Struct describing the payload, nonce and deadline.
    /// @return Digest to be signed by the declared signer.
    function typedDigest(Authorization memory authorization) public view returns (bytes32) {
        bytes32 structHash = keccak256(
            abi.encode(
                AUTHORIZATION_TYPEHASH,
                authorization.signer,
                authorization.payloadHash,
                authorization.nonce,
                authorization.deadline
            )
        );
        return keccak256(abi.encodePacked("\x19\x01", domainSeparator, structHash));
    }

    /// @notice Verifies an authorisation including deadline and nonce checks.
    /// @param authorization Struct describing the payload, nonce and deadline.
    /// @param v Recovery id.
    /// @param r First half of the signature.
    /// @param s Second half of the signature.
    /// @return True when the signature is valid, unexpired and unused.
    function verifyAuthorization(Authorization memory authorization, uint8 v, bytes32 r, bytes32 s)
        public
        view
        returns (bool)
    {
        if (authorization.deadline < block.timestamp) return false;
        if (_usedNonces[authorization.signer][authorization.nonce]) return false;
        return verifyFor(authorization.signer, typedDigest(authorization), v, r, s);
    }

    /// @notice Consumes an authorisation, burning its nonce exactly once.
    /// @dev Reverts rather than returning false so a failed call is unambiguous.
    /// @param authorization Struct describing the payload, nonce and deadline.
    /// @param v Recovery id.
    /// @param r First half of the signature.
    /// @param s Second half of the signature.
    function consume(Authorization calldata authorization, uint8 v, bytes32 r, bytes32 s)
        external
    {
        if (authorization.deadline < block.timestamp) {
            revert ExpiredAuthorization(authorization.deadline, block.timestamp);
        }
        if (_usedNonces[authorization.signer][authorization.nonce]) {
            revert NonceAlreadyUsed(authorization.signer, authorization.nonce);
        }
        address recovered = recover(typedDigest(authorization), v, r, s);
        if (recovered != authorization.signer) {
            revert InvalidSignature(authorization.signer, recovered);
        }
        _usedNonces[authorization.signer][authorization.nonce] = true;
        uint256 floor = authorization.nonce + 1;
        if (floor > _nonceFloor[authorization.signer]) {
            _nonceFloor[authorization.signer] = floor;
        }
        emit AuthorizationConsumed(
            authorization.signer,
            authorization.nonce,
            authorization.payloadHash
        );
    }

    /// @notice Batch form of {verifyFor} for a single expected account.
    /// @param expected Account expected to have signed every digest.
    /// @param hashes Digests that were signed.
    /// @param vs Recovery ids.
    /// @param rs First halves of the signatures.
    /// @param ss Second halves of the signatures.
    /// @return results One boolean per entry, in input order.
    function verifyBatch(
        address expected,
        bytes32[] calldata hashes,
        uint8[] calldata vs,
        bytes32[] calldata rs,
        bytes32[] calldata ss
    ) external view returns (bool[] memory results) {
        uint256 length = hashes.length;
        if (vs.length != length || rs.length != length || ss.length != length) {
            revert LengthMismatch(length, vs.length);
        }
        results = new bool[](length);
        for (uint256 i = 0; i < length; i++) {
            results[i] = verifyFor(expected, hashes[i], vs[i], rs[i], ss[i]);
        }
    }

    /// @notice Wraps an arbitrary payload with the domain separator.
    /// @param payload Raw bytes published off-chain.
    /// @return Domain bound digest that can be stored on-chain.
    function payloadDigest(bytes calldata payload) external view returns (bytes32) {
        return keccak256(abi.encodePacked(domainSeparator, payload));
    }

    /// @notice Reports whether a nonce was already consumed for a signer.
    /// @param signer Account that owns the nonce space.
    /// @param nonce Nonce to look up.
    /// @return True when the nonce is burned.
    function isNonceUsed(address signer, uint256 nonce) public view returns (bool) {
        return _usedNonces[signer][nonce];
    }

    /// @notice Highest consumed nonce plus one for a signer, zero when unused.
    /// @param signer Account that owns the nonce space.
    /// @return Highest observed nonce plus one.
    function nonceFloor(address signer) external view returns (uint256) {
        return _nonceFloor[signer];
    }
}
