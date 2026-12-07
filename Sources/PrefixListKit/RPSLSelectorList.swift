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
import Foundation

/// A permit-only union of concrete selectors for route announcements of one family.
public struct RPSLSelectorList<Family: IPAddressFamily>: Sendable {
    public let name: PrefixListName
    /// Distinct selectors in numeric base, base length, lower bound, then upper bound order.
    public let selectors: [NetworkPrefixRange<Family>]

    public init(name: PrefixListName, selectors: [NetworkPrefixRange<Family>]) throws {
        guard !selectors.isEmpty else { throw RPSLSelectorListError.emptyList }
        self.name = name
        self.selectors = Set(selectors).sorted { lhs, rhs in
            let a = lhs.network
            let b = rhs.network
            if a.prefix != b.prefix { return a.prefix < b.prefix }
            if a.prefixLength != b.prefixLength { return a.prefixLength < b.prefixLength }
            if lhs.lowerPrefixLength != rhs.lowerPrefixLength { return lhs.lowerPrefixLength < rhs.lowerPrefixLength }
            return lhs.upperPrefixLength < rhs.upperPrefixLength
        }
    }

    /// True if any input selector contains this announcement, independent of vendor lookup order.
    public func matches(_ announcement: IPNetwork<Family>) -> Bool {
        selectors.contains { $0.contains(announcement) }
    }
}

public enum RPSLSelectorListError: Error, Equatable, LocalizedError, CustomStringConvertible {
    case emptyList
    case entryLimitExceeded(limit: Int)
    case unqualifiedJunosBands(base: String)

    public var description: String {
        switch self {
        case .emptyList:
            "Expected at least one RPSL selector."
        case .entryLimitExceeded(let limit):
            "Generated selector list exceeds the configured output budget of \(limit) entries."
        case .unqualifiedJunosBands(let base):
            "Junos route-filter-list at \(base) requires disjoint prefix-length bands; this encoding is not verified. No configuration was generated."
        }
    }

    public var errorDescription: String? { description }
}
