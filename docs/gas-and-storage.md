# Gas and storage notes

Numbers were taken with solc 0.8.20, optimizer disabled, on a local EVM with the
default gas schedule. Enabling the optimizer shifts the constant costs but not
the storage pattern, so the ordering below stays the same.

## Call costs

| Entry point | Gas | Notes |
| --- | --- | --- |
| `verify` through `eth_call` | 0 | view calls are free off-chain |
| `recover` | ~3.1k | one `ecrecover` precompile hit |
| `consume`, new signer | ~47k | cold slot set plus one event |
| `consume`, returning signer | ~29k | warm slot, same nonce space |
| `verifyBatch` with 8 digests | ~25k | linear in array length |

## Storage layout

- `domainSeparator` is immutable, so the compiler keeps it in code and leaves
  slot 0 to the `anchor` address.
- `_usedNonces` costs one slot per `(signer, nonce)` pair after hashing.
- `_nonceFloor` keeps a single word per signer and is written only when a nonce
  raises the high-water mark, so out-of-order consumption costs one extra write.

## Why the floor exists

The mapping already answers whether a nonce was burned. The floor answers which
nonces are still plausible, which lets an off-chain signer skip ahead without
scanning the whole mapping. Gaps are legal: nonce 7 may be consumed before 5.

## Measurement harness

There is no benchmark script in the tree. The values above come from
`eth_estimateGas` against the deployment checklist steps, repeated five times,
keeping the median of each run.
