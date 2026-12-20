# prefixlist

Render exact route announcements or a set of concrete RPSL prefix selectors as named
Junos or Cisco IOS XE configuration. The CLI reads stdin and writes configuration
to stdout. The same renderers are available in the Swift library `PrefixListKit`.
Neither component contacts a router.

[0.1.0 release notes](Documentation/ReleaseNotes/0.1.0.md)

## Install with Homebrew

The [RouteObjects tap](https://github.com/RouteObjects/homebrew-tap) provides
prebuilt binaries for macOS 15+ and Linux on ARM64 and x86_64. No Swift
toolchain is required.

```sh
brew install RouteObjects/tap/prefixlist
prefixlist --version
```

## Build and run

To build from source, use Swift 6.2 or later on macOS 15+ or Linux.
The library also targets iOS 18+.
Build the [0.1.0 source release](https://github.com/RouteObjects/prefixlist/releases/tag/0.1.0)
from the tag in a standalone checkout:

```sh
swift build --force-resolved-versions -c release --product prefixlist
.build/release/prefixlist --version  # 0.1.0
.build/release/prefixlist --help
printf '%s\n' 192.0.2.0/25 192.0.2.128/25 |
  .build/release/prefixlist --vendor junos --name CUSTOMERS
```

```text
set policy-options prefix-list CUSTOMERS 192.0.2.0/25
set policy-options prefix-list CUSTOMERS 192.0.2.128/25
```

The remaining examples assume `prefixlist` is on your `PATH`.

## Why there is no aggregation

A Junos routing policy using `from prefix-list CUSTOMERS` tests **both network
bits and prefix length**. Either listed /25 matches. The covering `192.0.2.0/24`
and the unlisted `192.0.2.0/26` do not. Replacing both /25s with their /24
preserves the covered addresses but selects a different announcement. This is
not a packet-address filter, `orlonger` selector, or accept/reject policy.
See [Juniper's routing-policy prefix-list documentation](https://www.juniper.net/documentation/us/en/software/junos/routing-policy/topics/concept/policy-configuring-prefix-lists-for-use-in-routing-policy-match-conditions.html).

The output **defines entries only**; it does not attach a policy, replace a
list, or remove stale entries. Both vendors' commands are additive. The exact-set
claim applies to the generated list, not to an existing device list after an
unchecked merge. Review configuration and manage replacement separately.

## Match announcements with RPSL selectors

Use `--rpsl-range` with **one selector per line**, all IPv4 or all IPv6.
An announcement matches if **any** selector contains that announcement.
Input order and duplicates do not change the output. Each selector consists of
an aligned base prefix and an optional caret operator:

| Input | Matching announcements |
| --- | --- |
| `192.0.2.0/24` | Only the /24 itself, equivalent to `192.0.2.0/24^24` |
| `192.0.2.0/24^+` | The /24 itself and every contained prefix through /32 |
| `192.0.2.0/24^-` | Every contained /25 through /32, but not the /24 |
| `192.0.2.0/24^26` | Only the four /26 prefixes inside this /24 |
| `192.0.2.0/24^25-27` | All contained /25, /26 and /27 prefixes |

For IPv6 the maximum length is /128. With a host base, `^+` selects that
host route exactly. A host's `^-` selects nothing: the CLI reports an error
on stderr, exits nonzero, and writes no configuration.

To render the same selector for either vendor:

```sh
printf '%s\n' '192.0.2.0/24^25-27' | prefixlist --vendor junos --name CUSTOMERS --rpsl-range
# set policy-options route-filter-list CUSTOMERS 192.0.2.0/24 prefix-length-range /25-/27

printf '%s\n' '192.0.2.0/24^25-27' | prefixlist --vendor ios-xe --name CUSTOMERS --rpsl-range
# ip prefix-list CUSTOMERS permit 192.0.2.0/24 ge 25 le 27
```

Both definitions select contained /25, /26 and /27 announcements. Neither
selects the /24 itself, a contained /28, or an adjacent network's /26. Junos
uses a **route-filter-list**, not the exact-mode prefix-list; reference the
correct object in the consuming policy. IOS XE uses `ipv6 prefix-list` for IPv6.
No matching subnets are enumerated. Use unpadded decimal lengths between
the base length and the family maximum, with the shorter bound first.
Chained operators and symbolic set names are not supported.

Bare CIDRs and caret expressions can appear together. A standalone bare
prefix renders as `exact` on Junos and as a permit entry without `ge` or `le`
on IOS XE. Even if every line is bare, `--rpsl-range` produces a Junos
`route-filter-list`. Omit the flag for a Junos `prefix-list`.

### Overlapping selectors

```sh
printf '%s\n' '192.0.2.0/24^26-27' '192.0.2.0/25^28' |
  prefixlist --vendor junos --name CUSTOMERS --rpsl-range
# set policy-options route-filter-list CUSTOMERS 192.0.2.0/24 prefix-length-range /26-/27
# set policy-options route-filter-list CUSTOMERS 192.0.2.0/25 prefix-length-range /26-/28
```

The /25 **adds** a permitted length without taking away the /26s and /27s
already permitted by its parent. [IOS XE](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9500/software/release/16-11/command_reference/b_1611_9500_cr/ip_routing_commands.html)
can express this union with permit entries. [Junos](https://www.juniper.net/documentation/us/en/software/junos/routing-policy/topics/concept/policy-configuring-route-lists-for-use-in-routing-policy-match-conditions.html)
normally selects the longest matching base *before* testing the length.
The renderer therefore carries inherited lengths into the child entry. No
`walkup` setting, prefix aggregation, or policy attachment is required.

**Junos limitation:** If the parent instead permits only /26 (`192.0.2.0/24^26`),
the child must permit /26 **or** /28, never /27. IOS XE can render that union.
For Junos, this tool rejects the entire configuration: two disjoint length
bands at the same base in a named route-filter-list have not been verified on a
device. It does not widen the range or silently omit either band.

Selector input is limited to 8 MiB and 100,000 records. The default output
budget is 85,325 generated entries (a tool limit, not a claim about device
capacity). Errors, including an invalid later record, produce no partial output.

See [RPSL prefix ranges (RFC 2622 §2)](https://www.rfc-editor.org/rfc/rfc2622.html#section-2),
[Junos named route filters](https://www.juniper.net/documentation/us/en/software/junos/routing-policy/topics/example/configuring-route-filter-lists-example.html),
and the IOS XE [IPv4](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9200/software/release/26-x/command_reference/b_26x_9200_cr/ip_routing_commands.html)
and [IPv6](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipv6/command/ipv6-xe-3se-3850-cr-book.pdf#page=108) command references.

## Use with the IRR tools

Put the optional tools on your `PATH`. Check the exit status of the whole
pipeline before using the generated configuration.

For an **AS-set**, use `irrresolve` 0.1.0 or later and `asroutes` 0.4.0 or later:

```bash
set -o pipefail
irrresolve as-set AS-CUSTOMERS |
  asroutes -4 --stdin |
  prefixlist --vendor junos --name CUSTOMERS
```

Use `-6` and a separate list name for IPv6. For a particular registry view,
give both lookup tools identical host, port, and sources. Their raw output
projects registry objects to bare prefixes; it is neither proof of live BGP
announcements nor an authorization decision. No registry lookup is performed
by `prefixlist`. Do not insert `cidrmerge` in this exact-announcement pipeline.

For a **route-set**, use `irrresolve` 0.2.0 or later.
Its raw output already contains exact prefixes and length selectors. Pipe it
directly into `prefixlist --rpsl-range`, one address family at a time:

```bash
set -o pipefail
irrresolve route-set -4 RS-CUSTOMERS |
  prefixlist --vendor junos --name CUSTOMERS4 --rpsl-range
irrresolve route-set -6 RS-CUSTOMERS |
  prefixlist --vendor ios-xe --name CUSTOMERS6 --rpsl-range
```

## Default exact mode

Default (exact) input is one aligned CIDR per line, all from one address family.
Choose `--vendor junos` or `--vendor ios-xe`. LF and CRLF
are accepted, including an unterminated final record. Exact duplicates are
removed; siblings and covered more-specifics are retained. Output is numeric
network order, then prefix length. The CLI rejects bare addresses, host bits,
blank lines, comments, mixed families, and length-range operators. Empty or
invalid input exits nonzero with no configuration on stdout. The input budget
is 8 MiB and 100,000 records. The tool caps exact lists at 85,325 distinct entries
for either renderer, based on the [Junos list limit](https://www.juniper.net/documentation/us/en/software/junos/cli-reference/topics/ref/statement/prefix-list-edit-policy-options.html).
Names use the tool's deliberately conservative
unquoted ASCII subset: `[A-Za-z][A-Za-z0-9_-]{0,62}`.

## Library

Declare the `PrefixListKit` product from `prefixlist` and the `CIDR` product
from `swift-cidr` 0.11.x directly in your SwiftPM target.

```swift
import CIDR
import PrefixListKit

let name = try PrefixListName("CUSTOMERS")
let list = try ExactPrefixList<V4>(name: name, prefixes: [
    IPv4Network("192.0.2.0/25")!, IPv4Network("192.0.2.128/25")!,
])
let matches = list.matches(IPv4Network("192.0.2.0/24")!)  // false
let text = JunosPrefixListRenderer.render(list)

// A family-typed union of swift-cidr selectors; no subnet expansion.
let base = IPv4Network("192.0.2.0/24")!
let child = IPv4Network("192.0.2.0/25")!
if let broader = base ^ (26...27), let narrower = child ^ 28 {
    let ranges = try RPSLSelectorList(name: name, selectors: [broader, narrower])
    assert(ranges.matches(IPv4Network("192.0.2.16/28")!))
    print(try RPSLRangeRenderer.junos(ranges), terminator: "")
    print(try RPSLRangeRenderer.iosXE(ranges), terminator: "")
}
```

`IPNetwork` values are already canonical; the CLI additionally rejects
misaligned *text* before it becomes a network. `V6` works identically.

## Verification

Run the library, CLI and in-process parity tests from this checkout:

```sh
swift test --force-resolved-versions
swift test --package-path IntegrationTests/ASLabPolicyParity --force-resolved-versions
```

The range parity tests evaluate the emitted Junos and IOS XE lists
under their separate lookup rules, checking IPv4 and IPv6 announcements against
the selector union and explicit expectations. They are
offline tests of the supported syntax, not device qualification.

The [in-process parity consumer](IntegrationTests/ASLabPolicyParity/README.md)
uses the released `swift-irrd-client` 0.3.0 with AS-LAB and RS-LAB fixtures.
No sibling checkout is needed for either test command.

### Native Junos validation

On 17 December 2026 an isolated **vJunos-router 26.2R1.7** imported real
iBGP announcements from FRRouting 10.3.1. The harness attached the generated
definitions to separate policies with a final reject. All **60 decisions**
matched the synthetic fixtures.

| Definition | IPv4 accepted / rejected | IPv6 accepted / rejected |
| --- | ---: | ---: |
| AS-LAB exact prefix-list | 2 / 2 | 2 / 2 |
| RS-LAB route-filter-list | 12 / 14 | 12 / 14 |

For example, `192.0.2.0/26` was rejected by the exact list of two /25s,
but accepted under `192.0.2.0/24^26-27`. The case counts above use each
fixture's own inputs. This test used frozen inputs, not a live registry.
It does not qualify IOS XE, other Junos versions, or device capacity.

### Optional CLI pipelines

With three built tools, run the optional real-pipe AS-LAB test:

```sh
python3 -B scripts/test-as-lab-pipeline.py --asroutes-checkout ../asroutes \
  ../irrresolve/.build/release/irrresolve ../asroutes/.build/release/asroutes \
  .build/release/prefixlist
```

It uses a scripted loopback IRRd peer, compares the emitted Junos commands
byte for byte, and checks exact announcement membership independently for
both address families. It does **not** load, commit, or evaluate configuration
on a Junos device.

For RS-LAB, build the two release binaries and run:

```sh
python3 -B scripts/test-rs-lab-pipeline.py --fixture ../irrresolve/Tests/Fixtures/RS-LAB \
  ../irrresolve/.build/release/irrresolve .build/release/prefixlist
```

This test serves RS-LAB over loopback and pipes `irrresolve route-set` directly
into `prefixlist --rpsl-range`. It checks each vendor's generated configuration
against 12 expected matches and 14 non-matches per family (104 checks in all).
It requires neither a public IRRd server nor a router.

## RouteObjects ecosystem

Other tools and libraries in the **Swift for Network Infrastructure** toolkit:

- [swift-cidr](https://github.com/RouteObjects/swift-cidr) — Typed IP networks, prefix ranges and ASNs.
- [swift-irrd-client](https://github.com/RouteObjects/swift-irrd-client) — The Swift library for IRRd queries.
- [irrresolve](https://github.com/RouteObjects/irrresolve) — Recursive AS-set and route-set lookups.
- [asroutes](https://github.com/RouteObjects/asroutes) — Direct IPv4 or IPv6 origin-route lookups.
- [aspathfilter](https://github.com/RouteObjects/aspathfilter) — Terminal-AS matches for ordered paths.

## License

Apache License 2.0; see [LICENSE](LICENSE). See [third-party notices](THIRD_PARTY_NOTICES.txt)
for dependency attribution and [SECURITY.md](SECURITY.md) for private reporting.
