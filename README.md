# prefixlist

Render a **named Junos routing-policy prefix list** from exact route prefixes.
The standalone Swift CLI reads stdin and writes configuration text to stdout.
The public `PrefixListKit` library exposes the same exact membership and rendering
without launching a subprocess. Neither component contacts a router.

Build with Swift 6.2 or later. The CLI is intended for macOS and Linux;
the package also exposes its reusable library to iOS 18+ projects.

```sh
swift build -c release --product prefixlist
printf '%s\n' 192.0.2.0/25 192.0.2.128/25 |
  .build/release/prefixlist --vendor junos --name CUSTOMERS
```

```text
set policy-options prefix-list CUSTOMERS 192.0.2.0/25
set policy-options prefix-list CUSTOMERS 192.0.2.128/25
```

### Why there is no aggregation

A Junos routing policy using `from prefix-list CUSTOMERS` tests **both network
bits and prefix length**. Either listed /25 matches. The covering `192.0.2.0/24`
and the unlisted `192.0.2.0/26` do not. Replacing both /25s with their /24
preserves the covered addresses but selects a different announcement. This is
not a packet-address filter, `orlonger` selector, or accept/reject policy.
See [Juniper's routing-policy prefix-list documentation](https://www.juniper.net/documentation/us/en/software/junos/routing-policy/topics/concept/policy-configuring-prefix-lists-for-use-in-routing-policy-match-conditions.html).

The output **defines entries only**; it does not attach a policy, replace a
list, or remove stale entries. Junos `set` lines are additive. The exact-set
claim applies to the generated list, not to an existing device list after an
unchecked merge. Review configuration and manage replacement separately.

### Use with the IRR tools

With the three executables on your path, use `irrresolve` 0.1.0 or later
and a build of `asroutes` with the `--stdin` flag (introduced for 0.4.0):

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

Input is one aligned CIDR per line, all from one address family. LF and CRLF
are accepted, including an unterminated final record. Exact duplicates are
removed; siblings and covered more-specifics are retained. Output is numeric
network order, then prefix length. The CLI rejects bare addresses, host bits,
blank lines, comments, mixed families, and length-range operators. Empty or
invalid input exits nonzero with no configuration on stdout. The input budget
is 8 MiB and 100,000 records; the [Junos list limit](https://www.juniper.net/documentation/us/en/software/junos/cli-reference/topics/ref/statement/prefix-list-edit-policy-options.html)
is 85,325 distinct entries. Names use the tool's deliberately conservative
unquoted ASCII subset: `[A-Za-z][A-Za-z0-9_-]{0,62}`.

### Library

```swift
import CIDR
import PrefixListKit

let name = try JunosPrefixListName("CUSTOMERS")
let list = try ExactPrefixList<V4>(name: name, prefixes: [
    IPv4Network("192.0.2.0/25")!, IPv4Network("192.0.2.128/25")!,
])
let matches = list.matches(IPv4Network("192.0.2.0/24")!)  // false
let text = JunosPrefixListRenderer.render(list)
```

Consumers importing `CIDR` should declare that product of `swift-cidr` directly.
`IPNetwork` values are already canonical; the CLI additionally rejects
misaligned *text* before it becomes a network. `V6` works identically.

### Verification

Run `swift test --force-resolved-versions` for the offline library and CLI
tests. With three built tools, run the optional real-pipe AS-LAB test:

```sh
python3 -B scripts/test-as-lab-pipeline.py --asroutes-checkout ../asroutes \
  ../irrresolve/.build/release/irrresolve ../asroutes/.build/release/asroutes \
  .build/release/prefixlist
```

It uses a scripted loopback IRRd peer, compares the emitted Junos commands
byte for byte, and checks exact announcement membership independently for
both address families. It does **not** load, commit, or evaluate configuration
on a Junos device. Sibling checkouts are unnecessary for normal builds and tests.

To exercise the same cases using only Swift library calls, run the separate
[AS-LAB in-process parity consumer](IntegrationTests/ASLabPolicyParity/README.md).

Apache License 2.0; see [LICENSE](LICENSE).
