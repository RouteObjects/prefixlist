# AS-LAB in-process policy parity

This test-only Swift package is a consumer of the public `IRRdClient` 0.2.0
and the local `PrefixListKit`. It has its own dependency graph and lockfile:
the shipping renderer does not import a registry client. Run from the
`prefixlist` checkout with Swift 6.2 or later:

```sh
swift test --package-path IntegrationTests/ASLabPolicyParity \
  --force-resolved-versions --filter asLabJunosExactPrefixListParity
```

The single parameterized test runs once per address family. It resolves
`AS-LAB` in source `LABA`, feeds its typed member ASNs to the origin client,
and passes the resulting networks directly to `ExactPrefixList`. It checks
both steps where information can be lost:

- Before making the list, AS64496 and AS64497 must each retain their own
  routes. Both origins include `192.0.2.0/25`; only AS64496 has its sibling.
- After making the list, the rendered bytes and exact announcement matches
  must agree with the [shell pipeline's hand-written cases](../../scripts/test-as-lab-pipeline.py):

| Family | Listed and must match | Not listed and must not match |
| --- | --- | --- |
| IPv4 | `192.0.2.0/25`, `192.0.2.128/25` | `192.0.2.0/24`, `192.0.2.0/26` |
| IPv6 | `2001:db8::/48`, `2001:db8:1::/48` | `2001:db8::/47`, `2001:db8::/49` |

Each case starts an ephemeral loopback peer **in the same test process**.
Its replies come from the unmodified [AS-LAB seed at swift-irrd-client 0.2.0](https://github.com/RouteObjects/swift-irrd-client/blob/0.2.0/Tests/Fixtures/AS-LAB/LABA.rpsl)
(SHA-256 `df3fafe6b71a9c1bbba787d79dd629e2c353b5709c2eaed5eaceb10c62dd7841`),
not the expected policy outputs. The peer understands only this fixture;
it is not an IRRd implementation. After dependency resolution no Internet
access, CLI binaries, or device are required. This is not a live registry
test, a Junos deployment, or a comparison with `bgpq4`.
