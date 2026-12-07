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

@Suite("Single RPSL selector: Junos and IOS XE announcement parity")
struct RPSLRangeParityTests {
    @Test func ipv4BoundsAndContainment() throws {
        try verify(
            IPv4Network.self, RPSLRangeRenderer.iosXE, "192.0.2.0/24", 25...27,
            [
                ("192.0.2.0/23", false), ("192.0.2.0/24", false), ("192.0.2.128/25", true),
                ("192.0.2.64/26", true), ("192.0.2.224/27", true), ("192.0.2.240/28", false),
                ("192.0.3.128/25", false),
            ])
    }

    @Test func ipv6BoundsAndContainment() throws {
        try verify(
            IPv6Network.self, RPSLRangeRenderer.iosXE, "2001:db8:1234::/48", 49...51,
            [
                ("2001:db8:1234::/48", false), ("2001:db8:1234:8000::/49", true),
                ("2001:db8:1234:4000::/50", true), ("2001:db8:1234:e000::/51", true),
                ("2001:db8:1234:1000::/52", false), ("2001:db8:1235:8000::/49", false),
            ])
    }

    @Test func baseBoundSingletonAndFamilyMaximum() throws {
        try verify(
            IPv4Network.self, RPSLRangeRenderer.iosXE, "192.0.2.0/24", 24...25,
            [("192.0.2.0/24", true), ("192.0.2.128/25", true), ("192.0.2.192/26", false)])
        try verify(
            IPv4Network.self, RPSLRangeRenderer.iosXE, "192.0.2.0/24", 26...26,
            [("192.0.2.0/25", false), ("192.0.2.64/26", true), ("192.0.2.64/27", false)])
        try verify(
            IPv6Network.self, RPSLRangeRenderer.iosXE, "2001:db8::/126", 127...128,
            [
                ("2001:db8::/126", false), ("2001:db8::2/127", true), ("2001:db8::3/128", true),
                ("2001:db8::4/128", false),
            ])
        try verify(
            IPv4Network.self, RPSLRangeRenderer.iosXE, "192.0.2.7/32", 32...32,
            [("192.0.2.6/31", false), ("192.0.2.7/32", true), ("192.0.2.6/32", false)])
    }

    @Test func ipv4OperatorsMatchAllAnnouncementsUnderSlash29() throws {
        try verifySmallTree(IPv4Network.self, RPSLRangeRenderer.iosXE, address: { "192.0.2.\($0)" })
    }

    @Test func ipv6OperatorsMatchAllAnnouncementsUnderSlash125() throws {
        try verifySmallTree(IPv6Network.self, RPSLRangeRenderer.iosXE, address: { "2001:db8::\($0)" })
    }

    private func verifySmallTree<F: IPAddressFamily>(
        _ type: IPNetwork<F>.Type, _ renderIOSXE: (PrefixListName, NetworkPrefixRange<F>) -> String,
        address: (Int) -> String
    ) throws {
        let length = F.bitWidth - 3
        let base = try #require(type.init("\(address(0))/\(length)"))
        // CHANGE: These four levels are the entire eight-address fixture, not a traversal
        // of the production selector. The expected decisions depend only on the fixture level.
        let offsets = [[0], [0, 4], [0, 2, 4, 6], Array(0...7)]
        let cases: [(NetworkPrefixRange<F>?, ClosedRange<Int>)] = [
            (base^+, 0...3), (base^-, 1...3), (base ^ (length + 2), 2...2),
            (base ^ length, 0...0), (base ^ F.bitWidth, 3...3), (base ^ ((length + 1)...(length + 2)), 1...2),
        ]
        for (result, levels) in cases {
            let selector = try #require(result)
            let bounded = base ^ ((length + levels.lowerBound)...(length + levels.upperBound))
            let equivalent = try #require(bounded)
            var decisions = [("\(address(0))/\(length - 1)", false)]  // covering announcement
            for (depth, members) in offsets.enumerated() {
                for offset in members {
                    decisions.append(("\(address(offset))/\(length + depth)", levels.contains(depth)))
                }
                decisions.append(("\(address(8))/\(length + depth)", false))  // outside base at this length
            }
            try check(selector, renderIOSXE, decisions, equivalent: equivalent)
        }
    }

    @Test func ipv4DefaultAndHostOperators() throws {
        try verifyExtremes(IPv4Network.self, RPSLRangeRenderer.iosXE, "0.0.0.0/0", "192.0.2.7/32", "192.0.2.6/32")
    }

    @Test func ipv6DefaultAndHostOperators() throws {
        try verifyExtremes(IPv6Network.self, RPSLRangeRenderer.iosXE, "::/0", "2001:db8::7/128", "2001:db8::6/128")
    }

    private func verifyExtremes<F: IPAddressFamily>(
        _ type: IPNetwork<F>.Type, _ renderIOSXE: (PrefixListName, NetworkPrefixRange<F>) -> String,
        _ rootText: String, _ hostText: String, _ neighborText: String
    ) throws {
        let root = try #require(type.init(rootText))
        let host = try #require(type.init(hostText))
        try check(root^+, renderIOSXE, [(rootText, true), (hostText, true)])
        let exclusive = root^-
        try check(#require(exclusive), renderIOSXE, [(rootText, false), (hostText, true)])
        let onlyDefault = root ^ 0
        try check(#require(onlyDefault), renderIOSXE, [(rootText, true), (hostText, false)])
        try check(host^+, renderIOSXE, [(hostText, true), (neighborText, false), (rootText, false)])
        let noDescendants = host^-
        #expect(noDescendants == nil)
    }

    private func verify<F: IPAddressFamily>(
        _ type: IPNetwork<F>.Type, _ renderIOSXE: (PrefixListName, NetworkPrefixRange<F>) -> String,
        _ base: String, _ lengths: ClosedRange<Int>, _ decisions: [(String, Bool)]
    ) throws {
        let network = try #require(type.init(base))
        let range = network ^ lengths
        let selector = try #require(range)
        try check(selector, renderIOSXE, decisions)
    }

    private func check<F: IPAddressFamily>(
        _ selector: NetworkPrefixRange<F>, _ renderIOSXE: (PrefixListName, NetworkPrefixRange<F>) -> String,
        _ decisions: [(String, Bool)], equivalent: NetworkPrefixRange<F>? = nil
    ) throws {
        let name = try PrefixListName("CUSTOMERS")
        let junosText = RPSLRangeRenderer.junos(name: name, selector: selector)
        let iosText = renderIOSXE(name, selector)
        if let equivalent {
            #expect(junosText == RPSLRangeRenderer.junos(name: name, selector: equivalent))
            #expect(iosText == renderIOSXE(name, equivalent))
        }
        let junos = try RenderedRule<F>(junos: junosText)
        let iosXE = try RenderedRule<F>(iosXE: iosText)
        for (text, expected) in decisions {
            let announcement = try #require(IPNetwork<F>(text))
            #expect(selector.contains(announcement) == expected, "RPSL: \(text)")
            #expect(junos.matches(announcement) == expected, "Junos: \(text)")
            #expect(iosXE.matches(announcement) == expected, "IOS XE: \(text)")
        }
    }
}

// CHANGE: Decode the emitted configuration, not the input selector. These readers model only
// this single-entry grammar, not device configuration, policy attachment or evaluation order.
private struct RenderedRule<F: IPAddressFamily> {
    let base: IPNetwork<F>
    let low: Int
    let high: Int

    init(junos line: String) throws {
        let words = line.split(whereSeparator: \.isWhitespace)
        try #require(words.starts(with: ["set", "policy-options", "route-filter-list", "CUSTOMERS"]))
        try #require(words.count == 6 || words.count == 7)
        base = try #require(IPNetwork<F>(String(words[4])))
        if words.count == 6 {
            try #require(words[5] == "exact")
            low = base.prefixLength.intValue
            high = low
        } else {
            try #require(words[5] == "prefix-length-range")
            let pair = words[6].split(separator: "-", omittingEmptySubsequences: false)
            try #require(pair.count == 2 && pair.allSatisfy { $0.first == "/" })
            low = try #require(Int(pair[0].dropFirst()))
            high = try #require(Int(pair[1].dropFirst()))
        }
    }

    init(iosXE line: String) throws {
        let words = line.split(whereSeparator: \.isWhitespace)
        let keyword: Substring = F.bitWidth == 32 ? "ip" : "ipv6"
        try #require(words.starts(with: [keyword, "prefix-list", "CUSTOMERS", "permit"]))
        try #require([5, 7, 9].contains(words.count))
        base = try #require(IPNetwork<F>(String(words[4])))
        let length = base.prefixLength.intValue
        var lower = length
        var upper = length
        var qualifiers = words.dropFirst(5)
        if qualifiers.first == "ge" {
            lower = try #require(Int(qualifiers[qualifiers.startIndex + 1]))
            try #require(lower > length)
            upper = F.bitWidth
            qualifiers = qualifiers.dropFirst(2)
        }
        if qualifiers.first == "le" {
            upper = try #require(Int(qualifiers[qualifiers.startIndex + 1]))
            qualifiers = qualifiers.dropFirst(2)
        }
        try #require(qualifiers.isEmpty && lower <= upper && upper <= F.bitWidth)
        low = lower
        high = upper
    }

    func matches(_ announcement: IPNetwork<F>) -> Bool {
        let length = announcement.prefixLength.intValue
        return low <= length && length <= high && base.contains(subnet: announcement)
    }
}
