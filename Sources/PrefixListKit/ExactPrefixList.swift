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

/// Failures that prevent creation of a complete, nonempty Junos prefix list.
public enum PrefixListError: Error, Equatable, LocalizedError, CustomStringConvertible {
    case invalidName
    case emptyList
    case tooManyPrefixes(limit: Int)

    public var description: String {
        switch self {
        case .invalidName:
            "The list name must start with an ASCII letter and contain at most 63 ASCII letters, digits, '_' or '-'."
        case .emptyList:
            "Expected at least one prefix; no configuration was generated."
        case .tooManyPrefixes(let limit):
            "A Junos prefix list may contain at most \(limit) distinct prefixes."
        }
    }

    public var errorDescription: String? { description }
}

/// One safe, unquoted Junos configuration token, restricted to `[A-Za-z][A-Za-z0-9_-]{0,62}`.
public struct JunosPrefixListName: Hashable, Sendable, CustomStringConvertible {
    public let value: String

    public init(_ value: String) throws {
        let bytes = value.utf8
        func isLetter(_ byte: UInt8) -> Bool { (65...90).contains(byte) || (97...122).contains(byte) }
        // CHANGE: Restrict the accepted token itself, rather than relying on CLI-only escaping.
        guard (1...63).contains(bytes.count), let first = bytes.first, isLetter(first),
            bytes.allSatisfy({ isLetter($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 })
        else {
            throw PrefixListError.invalidName
        }
        self.value = value
    }

    public var description: String { value }
}

/// A single-family set of exact route announcement identities. An entry does not match its subnets.
public struct ExactPrefixList<Family: IPAddressFamily>: Sendable {
    public let name: JunosPrefixListName
    /// Unique canonical networks, ordered by network bits and then prefix length.
    public let prefixes: [IPNetwork<Family>]

    /// Junos documents a maximum of 85,325 entries in one prefix list.
    public static var maximumEntries: Int { 85_325 }

    /// Rejects an empty list or more distinct entries than Junos can represent.
    public init(name: JunosPrefixListName, prefixes: [IPNetwork<Family>]) throws {
        guard !prefixes.isEmpty else { throw PrefixListError.emptyList }
        var entries = Set<IPNetwork<Family>>()
        entries.reserveCapacity(min(prefixes.count, Self.maximumEntries))
        for prefix in prefixes {
            entries.insert(prefix)
            guard entries.count <= Self.maximumEntries else {
                throw PrefixListError.tooManyPrefixes(limit: Self.maximumEntries)
            }
        }
        self.name = name
        self.prefixes = entries.sorted(by: Self.precedes)
    }

    /// Checks exact (network, length) membership in O(log n), not address coverage or containment.
    public func matches(_ announcement: IPNetwork<Family>) -> Bool {
        // CHANGE: Search exact entries in their render order; never aggregate siblings or drop more-specifics.
        var lower = 0
        var upper = prefixes.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            let entry = prefixes[middle]
            if entry == announcement { return true }
            if Self.precedes(entry, announcement) {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        return false
    }

    private static func precedes(_ lhs: IPNetwork<Family>, _ rhs: IPNetwork<Family>) -> Bool {
        lhs.prefix == rhs.prefix ? lhs.prefixLength < rhs.prefixLength : lhs.prefix < rhs.prefix
    }
}
