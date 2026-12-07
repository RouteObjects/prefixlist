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

@Suite("Multiple RPSL selectors: announcement union and vendor parity")
struct MultiSelectorParityTests {
    @Test func fiveRowIPv4Overlap() throws {
        try verifyOverlap(
            IPv4Network.self, { try RPSLRangeRenderer.iosXE($0) },
            parent: "192.0.2.0/24", child: "192.0.2.0/25",
            partition: ["192.0.2.0/27", "192.0.2.32/27", "192.0.2.64/27", "192.0.2.96/27"],
            decisions: [
                ("192.0.2.64/26", true, true), ("192.0.2.16/28", true, true), ("192.0.2.32/27", false, true),
                ("192.0.2.128/26", true, true), ("192.0.2.128/28", false, false),
            ])
    }

    @Test func fiveRowIPv6Overlap() throws {
        try verifyOverlap(
            IPv6Network.self, { try RPSLRangeRenderer.iosXE($0) },
            parent: "2001:db8::/48", child: "2001:db8::/49",
            partition: ["2001:db8::/51", "2001:db8:0:2000::/51", "2001:db8:0:4000::/51", "2001:db8:0:6000::/51"],
            decisions: [
                ("2001:db8:0:4000::/50", true, true), ("2001:db8:0:1000::/52", true, true),
                ("2001:db8:0:2000::/51", false, true), ("2001:db8:0:8000::/50", true, true),
                ("2001:db8:0:8000::/52", false, false),
            ])
    }

    private func verifyOverlap<F: IPAddressFamily>(
        _ type: IPNetwork<F>.Type, _ iosXE: (RPSLSelectorList<F>) throws -> String,
        parent: String, child: String, partition: [String],
        decisions: [(String, Bool, Bool)]
    ) throws {
        let name = try PrefixListName("CUSTOMERS")
        let base = try #require(type.init(parent))
        let nested = try #require(type.init(child))
        let length = base.prefixLength.intValue
        let p = try #require(base.exactly(length + 2))
        let c = try #require(nested.exactly(length + 4))
        let original = try RPSLSelectorList(name: name, selectors: [p, c])
        let ios = try DecodedList<F>(iosXE(original), .iosXE)
        let naive = try DecodedList<F>(
            RPSLRangeRenderer.junos(name: name, selector: p) + RPSLRangeRenderer.junos(name: name, selector: c), .junos)
        #expect(throws: RPSLSelectorListError.unqualifiedJunosBands(base: child)) {
            try RPSLRangeRenderer.junos(original)
        }

        // Two explicit length sets at the *same* child base are unqualified on Junos.
        // This equivalent test input uses distinct, deeper bases; it isn't an output expansion algorithm.
        let parts = try partition.map { input in
            let subnet = try #require(type.init(input))
            return try #require(subnet.exactly(length + 4))
        }
        let partitioned = try RPSLSelectorList(name: name, selectors: [p] + parts)
        let equivalentJunos = try DecodedList<F>(RPSLRangeRenderer.junos(partitioned), .junos)

        // With the intervening length enabled, the same nested bases *are* representable on both vendors.
        let continuous = try #require(base.between((length + 2)...(length + 3)))
        let bridged = try RPSLSelectorList(name: name, selectors: [continuous, c])
        let bridgedJunos = try DecodedList<F>(RPSLRangeRenderer.junos(bridged), .junos)
        let bridgedIOS = try DecodedList<F>(iosXE(bridged), .iosXE)
        for (text, expected, contiguousExpected) in decisions {
            let route = try #require(type.init(text))
            #expect(original.matches(route) == expected)
            #expect(ios.matches(route) == expected)
            #expect(partitioned.matches(route) == expected)
            #expect(equivalentJunos.matches(route) == expected)
            #expect(bridged.matches(route) == contiguousExpected)
            #expect(bridgedJunos.matches(route) == contiguousExpected)
            #expect(bridgedIOS.matches(route) == contiguousExpected)
        }
        let shadowed = try #require(type.init(decisions[0].0))
        #expect(original.matches(shadowed) && !naive.matches(shadowed))
    }

    @Test func exhaustiveIPv4NestedSelectors() throws {
        try verifyTree(IPv4Network.self, { try RPSLRangeRenderer.iosXE($0) }, address: { "192.0.2.\($0)" })
    }

    @Test func identicalBasesLeaveAHoleUnlessAnAncestorFillsIt() throws {
        let name = try PrefixListName("CUSTOMERS")
        let child = try #require(IPv4Network("192.0.2.0/25"))
        let lower = try #require(child.exactly(26))
        let upper = try #require(child.exactly(28))
        let adjacent = try #require(child.exactly(27))
        let sameBase = try RPSLSelectorList(name: name, selectors: [adjacent, lower])
        #expect(
            try RPSLRangeRenderer.junos(sameBase)
                == "set policy-options route-filter-list CUSTOMERS 192.0.2.0/25 prefix-length-range /26-/27\n")
        let list = try RPSLSelectorList(name: name, selectors: [upper, lower])
        #expect(throws: RPSLSelectorListError.unqualifiedJunosBands(base: child.description)) {
            try RPSLRangeRenderer.junos(list)
        }
        let ios = try DecodedList<V4>(RPSLRangeRenderer.iosXE(list), .iosXE)
        let gap = try #require(IPv4Network("192.0.2.32/27"))
        #expect(!ios.matches(gap) && !list.matches(gap))
        let parent = try #require(IPv4Network("192.0.2.0/24"))
        let middle = try #require(parent.exactly(27))
        let closed = try RPSLSelectorList(name: name, selectors: [upper, middle, lower])
        let j = try DecodedList<V4>(RPSLRangeRenderer.junos(closed), .junos)
        let i = try DecodedList<V4>(RPSLRangeRenderer.iosXE(closed), .iosXE)
        for (text, expected) in [
            ("192.0.2.0/25", false), ("192.0.2.64/26", true), ("192.0.2.32/27", true),
            ("192.0.2.16/28", true), ("192.0.2.16/29", false), ("192.0.2.128/26", false),
            ("192.0.2.128/27", true), ("192.0.2.128/28", false),
        ] {
            let route = try #require(IPv4Network(text))
            #expect(closed.matches(route) == expected)
            #expect(j.matches(route) == expected)
            #expect(i.matches(route) == expected)
        }
    }

    @Test func emitBudgetsCountActualCommands() throws {
        let name = try PrefixListName("CUSTOMERS")
        #expect(throws: RPSLSelectorListError.emptyList) {
            try RPSLSelectorList<V4>(name: name, selectors: [])
        }
        let parent = try #require(IPv4Network("192.0.2.0/24"))
        let child = try #require(IPv4Network("192.0.2.0/25"))
        let broad = parent^+
        let redundant = try #require(child.exactly(26))
        let list = try RPSLSelectorList(name: name, selectors: [broad, redundant, broad])
        #expect(
            try RPSLRangeRenderer.junos(list, entryLimit: 1) == RPSLRangeRenderer.junos(name: name, selector: broad))
        #expect(throws: RPSLSelectorListError.entryLimitExceeded(limit: 0)) {
            try RPSLRangeRenderer.junos(list, entryLimit: 0)
        }
        #expect(try RPSLRangeRenderer.iosXE(list, entryLimit: 2).split(separator: "\n").count == 2)
        #expect(throws: RPSLSelectorListError.entryLimitExceeded(limit: 1)) {
            try RPSLRangeRenderer.iosXE(list, entryLimit: 1)
        }
    }

    @Test func exhaustiveIPv6NestedSelectors() throws {
        try verifyTree(IPv6Network.self, { try RPSLRangeRenderer.iosXE($0) }, address: { "2001:db8::\($0)" })
    }

    private func verifyTree<F: IPAddressFamily>(
        _ type: IPNetwork<F>.Type, _ iosXE: (RPSLSelectorList<F>) throws -> String, address: (Int) -> String
    ) throws {
        let name = try PrefixListName("CUSTOMERS")
        let length = F.bitWidth - 3
        func net(_ offset: Int, _ level: Int) throws -> IPNetwork<F> {
            try #require(type.init("\(address(offset))/\(length + level)"))
        }
        let a = try #require(net(0, 0).exactly(length + 1))
        let b = try #require(net(0, 1).exactly(length + 2))
        let c = try #require(net(0, 2).exactly(length + 3))
        let d = try #require(net(6, 2).exactly(length + 3))
        let list = try RPSLSelectorList(name: name, selectors: [a, b, c, d])
        let permuted = try RPSLSelectorList(name: name, selectors: [d, b, a, c, d, a])
        let jText = try RPSLRangeRenderer.junos(list)
        let iText = try iosXE(list)
        #expect(try RPSLRangeRenderer.junos(permuted) == jText)
        #expect(try iosXE(permuted) == iText)
        let junos = try DecodedList<F>(jText, .junos)
        let ios = try DecodedList<F>(iText, .iosXE)
        // CHANGE: Hand-specified fixture membership, independent of either emitter or IP containment code.
        for (level, offsets) in [[0], [0, 4], [0, 2, 4, 6], Array(0...7)].enumerated() {
            for offset in offsets + [8] {
                let expected =
                    offset < 8
                    && (level == 1 || (level == 2 && offset < 4) || (level == 3 && (offset < 2 || offset >= 6)))
                let route = try net(offset, level)
                #expect(list.matches(route) == expected, "reference: \(route)")
                #expect(junos.matches(route) == expected, "Junos: \(route)")
                #expect(ios.matches(route) == expected, "IOS XE: \(route)")
            }
        }
        let covering = try net(0, -1)
        #expect(!list.matches(covering) && !junos.matches(covering) && !ios.matches(covering))
    }
}

private struct DecodedList<F: IPAddressFamily> {
    enum Syntax { case junos, iosXE }
    let entries: [RenderedRule<F>]
    let syntax: Syntax

    init(_ text: String, _ syntax: Syntax) throws {
        try #require(text.hasSuffix("\n"))
        self.syntax = syntax
        entries = try text.dropLast().split(separator: "\n", omittingEmptySubsequences: false).map {
            switch syntax {
            case .junos: try RenderedRule(junos: String($0))
            case .iosXE: try RenderedRule(iosXE: String($0))
            }
        }
        // This implementation must not rely on repeated bases in a named Junos list.
        if syntax == .junos { try #require(Set(entries.map(\.base)).count == entries.count) }
    }

    func matches(_ route: IPNetwork<F>) -> Bool {
        switch syntax {
        case .iosXE: return entries.first { $0.matches(route) } != nil  // all entries are permits
        case .junos:
            // CHANGE: Find the longest containing base *before* testing lengths. A failed match
            // does not fall back to an ancestor under default (no-walkup) evaluation.
            let winner = entries.filter { $0.base.contains(subnet: route) }.max {
                $0.base.prefixLength < $1.base.prefixLength
            }
            return winner?.matches(route) ?? false
        }
    }
}
