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
import Testing

/// Test interpreter for only the two permit-list syntaxes emitted for RS-LAB, not a router.
struct RenderedPolicy<F: IPAddressFamily> {
    enum Vendor { case junos, iosXE }

    private let vendor: Vendor
    private let entries: [Entry]

    init(_ text: String, _ vendor: Vendor) throws {
        try #require(text.hasSuffix("\n"))
        self.vendor = vendor
        entries = try text.dropLast().split(separator: "\n", omittingEmptySubsequences: false).map {
            try Entry($0, vendor: vendor)
        }
        if vendor == .junos {
            try #require(Set(entries.map(\.base)).count == entries.count)
        }
    }

    func matches(_ announcement: IPNetwork<F>) -> Bool {
        // CHANGE: Evaluate the emitted rules, not the original selectors. Junos chooses a longest
        // base before checking its length bounds; IOS XE accepts any qualifying permit here.
        let covering = entries.filter { $0.base.contains(subnet: announcement) }
        let length = announcement.prefixLength.intValue
        switch vendor {
        case .junos:
            let winner = covering.max { $0.base.prefixLength < $1.base.prefixLength }
            return winner?.lengths.contains(length) ?? false
        case .iosXE:
            return covering.contains { $0.lengths.contains(length) }
        }
    }

    private struct Entry {
        let base: IPNetwork<F>
        let lengths: ClosedRange<Int>

        init(_ line: Substring, vendor: Vendor) throws {
            let cidr: Substring
            let lower: Substring?
            let upper: Substring?
            switch vendor {
            case .junos:
                let pattern =
                    #/set policy-options route-filter-list CUSTOMERS (\S+) (?:exact|prefix-length-range /([0-9]+)-/([0-9]+))/#
                let match = try #require(line.wholeMatch(of: pattern))
                (cidr, lower, upper) = (match.1, match.2, match.3)
            case .iosXE:
                let pattern = #/(ip|ipv6) prefix-list CUSTOMERS permit (\S+)(?: ge ([0-9]+))?(?: le ([0-9]+))?/#
                let match = try #require(line.wholeMatch(of: pattern))
                try #require(match.1 == (F.bitWidth == 32 ? "ip" : "ipv6"))
                (cidr, lower, upper) = (match.2, match.3, match.4)
            }
            base = try #require(IPNetwork<F>(String(cidr)))
            try #require(base.description == cidr)
            let length = base.prefixLength.intValue
            let low = try lower.map { try #require(Int($0)) } ?? length
            let high = try upper.map { try #require(Int($0)) } ?? (lower == nil ? length : F.bitWidth)
            try #require(low >= length && low <= high && high <= F.bitWidth)
            if vendor == .iosXE, lower != nil { try #require(low > length) }
            lengths = low...high
        }
    }
}
