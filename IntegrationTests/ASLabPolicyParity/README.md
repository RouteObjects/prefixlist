# AS-LAB and RS-LAB in-process policy parity

This test-only Swift package composes the public APIs of `IRRdClient` and
`PrefixListKit` without running either CLI. It has its own dependency graph
and lockfile; the shipping renderer does not import a registry client.

Use Swift 6.2 or later. The test package uses the renderer in this checkout
and the published [`swift-irrd-client` 0.3.0](https://github.com/RouteObjects/swift-irrd-client/tree/0.3.0).
No sibling checkouts are needed. From the `prefixlist` root, run:

```sh
swift test --package-path IntegrationTests/ASLabPolicyParity --force-resolved-versions
```

Each test starts an ephemeral loopback peer in the same process. Its replies
come from the frozen single-source RPSL records, never the expected results.
The peer only understands these fixtures. After dependency resolution the
tests require no Internet access or routers. They do not qualify a live IRRd
server, evaluate policy on devices, or compare against `bgpq4`.

## AS-LAB: exact announcements

`asLabJunosExactPrefixListParity` runs once per address family. It resolves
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

The [AS-LAB seed at swift-irrd-client 0.3.0](https://github.com/RouteObjects/swift-irrd-client/blob/0.3.0/Tests/Fixtures/AS-LAB/LABA.rpsl)
is unmodified (SHA-256 `df3fafe6b71a9c1bbba787d79dd629e2c353b5709c2eaed5eaceb10c62dd7841`).

## RS-LAB: exact and bounded selectors

`rsLabRouteSetPolicyParity` resolves `RS-LAB` once. Both typed selector arrays
pass directly to `RPSLSelectorList` without serializing or expanding subnets:

```swift
let result = try await client.resolveRouteSet(RouteSetName("RS-LAB"))
let list = try RPSLSelectorList(name: PrefixListName("CUSTOMERS"), selectors: result.ipv4Selectors)
let junos = try RPSLRangeRenderer.junos(list)
let iosXE = try RPSLRangeRenderer.iosXE(list)
```

The [RS-LAB snapshot and expected JSON tables](Tests/ASLabParityTests/Fixtures/RS-LAB)
match the [0.3.0 fixture](https://github.com/RouteObjects/swift-irrd-client/tree/0.3.0/Tests/Fixtures/RS-LAB).
For each family, the test checks six distinct selectors. It compares 12
matching and 14 excluded announcements against the typed list and both
rendered configurations.
That is 52 typed decisions and 104 vendor decisions. The test interpreter
selects the longest containing Junos base before checking its length range;
on IOS XE any matching permit entry suffices. This catches a child that
accidentally hides a parent's permitted lengths as well as a bare exact
prefix that accidentally admits more-specifics.
