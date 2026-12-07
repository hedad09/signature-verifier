# Deployment checklist

## Before deploying

1. Decide the domain name and version strings; both are hashed into the
   separator and cannot be changed after construction.
2. Confirm the `chainId` argument matches the target network, not a fork.
3. Pick the anchor signer. It rotates later through `setAnchor`, but the first
   value is the only one that can authorise that rotation.
4. Compile with a pinned compiler: `solc --version` must report 0.8.20 or newer.

## Deploy

```sh
solc --bin --abi src/SignatureVerifier.sol
# send the bytecode with the domain tuple and anchor address as constructor args
```

## After deploying

- Read back `domainSeparator()` and compare it with the value computed off-chain.
- Call `verify` with a known good signature and expect `true`.
- Call `consume` twice with the same nonce; the second call must revert with
  `NonceAlreadyUsed`.
- Record the deployment block so indexers can start from it.

## Replay surface

Nonces are scoped to `(signer, nonce)`, so two signers may use the same numeric
nonce. Cross-chain replay is blocked by the chain id inside the separator, and
cross-contract replay by the `verifyingContract` field.

## Rollback

1. Call `setAnchor` from the current anchor and point it at the fallback key.
2. Leave the deployment address in place; burned nonces stay burned, so an
   authorisation accepted by the old key cannot be replayed against the new one.
3. Rebuild pending authorisations against the fallback domain and re-sign them.
4. Update the indexer start block only if a fresh deployment is used instead.
