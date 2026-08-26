# signature-verifier

A single-file Solidity contract that verifies ECDSA signatures over typed payloads and burns one nonce per accepted authorisation. No imports, no proxies, no external libraries: it compiles with any solc 0.8.20 or newer.

## Quick start

```sh
git clone https://github.com/hedad09/signature-verifier.git
cd signature-verifier
solc --bin --abi src/SignatureVerifier.sol
```

The compiler writes one binary and one ABI blob to standard output:

```
======= src/SignatureVerifier.sol:SignatureVerifier =======
Binary:
608060405234801561001057600080fd5b50610a3f806100206000396000f3fe...
Contract JSON ABI
[{"inputs":[{"components":[{"internalType":"string","name":"name",...
```

## How it works

1. The constructor hashes the domain descriptor once and stores the result in `domainSeparator`.
2. `typedDigest` folds that separator, the `Authorization` struct and the typehashes into one 32 byte digest.
3. `verify` and `verifyFor` recover the signer with `ecrecover` and compare against the expected address; malformed input returns `false` instead of reverting.
4. `recover` is the strict variant: it reverts on `v` outside `{27, 28}` and on high-`s` signatures.
5. `consume` is the only state-changing path. It checks the deadline, rejects a burned nonce, recovers the signer, then marks the nonce and raises the per-signer floor.

## Function reference

| Function | Mutability | Purpose |
| --- | --- | --- |
| `verify(hash, v, r, s)` | view | Compare a recovery against the anchor signer |
| `verifyFor(expected, hash, v, r, s)` | view | Compare against any address, never reverts |
| `recover(hash, v, r, s)` | pure | Strict recovery with malleability checks |
| `typedDigest(authorization)` | view | Domain bound digest of an authorisation |
| `verifyAuthorization(authorization, v, r, s)` | view | Deadline and nonce aware verification |
| `consume(authorization, v, r, s)` | nonpayable | Burn the nonce and emit `AuthorizationConsumed` |
| `verifyBatch(expected, hashes, vs, rs, ss)` | view | Batch form of `verifyFor` |
| `isNonceUsed(signer, nonce)` | view | Nonce lookup |
| `nonceFloor(signer)` | view | Highest observed nonce plus one |
| `setAnchor(newAnchor)` | nonpayable | Anchor rotation, callable by the anchor only |

## Off-chain payloads

`payload.schema.json` mirrors the on-chain struct for tooling that builds authorisations. Hashes are hex strings, `nonce` is a decimal string so JavaScript consumers keep precision, and `deadline` is a Unix timestamp.

```sh
python3 scripts/abi_manifest.py > build/manifest.json
```

The manifest lists every function with its visibility and mutability, which is enough to regenerate a typed client without a compiler plugin.

## Project layout

```
src/SignatureVerifier.sol     contract, structs, errors and events
payload.schema.json           off-chain shape of an authorisation
scripts/abi_manifest.py       stdlib-only ABI surface extractor
docs/gas-and-storage.md       measured costs and storage layout
docs/deployment-checklist.md  pre-flight steps for a new chain
```

## Development and tests

There is no package manager in the loop. Compile the contract, then check that the manifest script still parses the source:

```sh
solc --bin --abi src/SignatureVerifier.sol > /dev/null
python3 scripts/abi_manifest.py | python3 -m json.tool > /dev/null
```

## Limitations

- Recovery accepts only the canonical low-`s` form; legacy high-`s` signatures are rejected.
- Nonces are per signer and monotonic in the floor view, but gaps are allowed on purpose.
- The contract never inspects the payload itself, only the hash that was signed.
