//===----------------------------------------------------------------------===//
//
// This source file is part of the prefixlist project.
//
// Copyright (c) 2026 Craig A. Munro
//
// Licensed under the Apache License, Version 2.0.
// See the LICENSE file for details.
//
// SPDX-License-Identifier: Apache-2.0
//
//===----------------------------------------------------------------------===//

import CIDR
import PrefixListKit
import Testing

@Suite("Exact announcement identity and Junos rendering")
struct ExactPrefixListTests {
    @Test("AS-LAB siblings are two announcements, not their covering network or an unlisted subnet")
    func asLab() throws {
        let left = try #require(IPv4Network("192.0.2.0/25"))
        let right = try #require(IPv4Network("192.0.2.128/25"))
        let list = try ExactPrefixList(name: JunosPrefixListName("AS-LAB"), prefixes: [right, left, left])

        #expect(list.matches(left))
        #expect(list.matches(right))
        let covering = try #require(IPv4Network("192.0.2.0/24"))
        let moreSpecific = try #require(IPv4Network("192.0.2.0/26"))
        #expect(!list.matches(covering))
        #expect(!list.matches(moreSpecific))
        #expect(list.prefixes == [left, right])
        #expect(
            JunosPrefixListRenderer.render(list)
                == "set policy-options prefix-list AS-LAB 192.0.2.0/25\nset policy-options prefix-list AS-LAB 192.0.2.128/25\n"
        )
    }

    @Test("IPv6 ordering is numeric; only explicitly listed lengths match")
    func ipv6MoreSpecifics() throws {
        let entries = try ["2001:db8:10::/48", "2001:db8:2::/48", "2001:db8:2::/64", "::/0"].map {
            try #require(IPv6Network($0))
        }
        let list = try ExactPrefixList(name: JunosPrefixListName("CUSTOMERS_v6"), prefixes: entries)
        #expect(list.prefixes.map(\.description) == ["::/0", "2001:db8:2::/48", "2001:db8:2::/64", "2001:db8:10::/48"])
        for entry in entries { #expect(list.matches(entry)) }
        let unlisted = try #require(IPv6Network("2001:db8:2::/56"))
        #expect(!list.matches(unlisted))
        let nonmemberHost = try #require(IPv6Network("2001:db8:ffff::1/128"))
        #expect(!list.matches(nonmemberHost))
        #expect(
            JunosPrefixListRenderer.render(list).hasSuffix(
                "set policy-options prefix-list CUSTOMERS_v6 2001:db8:10::/48\n"))
    }

    @Test("An empty list cannot be rendered as a successful configuration")
    func empty() throws {
        let name = try JunosPrefixListName("EMPTY")
        #expect(throws: PrefixListError.emptyList) { try ExactPrefixList<V4>(name: name, prefixes: []) }
    }

    @Test("A conservative single-token Junos name is required")
    func names() throws {
        for name in ["a", "AS-LAB", "Customers_v6", "Z" + String(repeating: "9", count: 62)] {
            #expect(try JunosPrefixListName(name).value == name)
        }
        for name in [
            "", "9Customers", "_x", "-X", "X Y", "X;delete", "X\nset", "X\tY", "X{Y", "\"X\"",
            "X\u{0}", "Café", String(repeating: "A", count: 64),
        ] {
            #expect(throws: PrefixListError.invalidName) { try JunosPrefixListName(name) }
        }
    }

    @Test("The Junos entry ceiling applies to distinct entries, not duplicate input records")
    func limit() throws {
        let name = try JunosPrefixListName("BOUNDARY")
        let maximum = ExactPrefixList<V4>.maximumEntries
        #expect(maximum == 85_325)
        var entries = (0..<maximum).map { IPv4Network(prefix: UInt32($0), prefixLength: .maximum) }
        entries.append(entries[0])
        #expect(try ExactPrefixList(name: name, prefixes: entries).prefixes.count == maximum)
        entries.append(IPv4Network(prefix: UInt32(maximum), prefixLength: .maximum))
        #expect(throws: PrefixListError.tooManyPrefixes(limit: maximum)) {
            try ExactPrefixList(name: name, prefixes: entries)
        }
    }
}
