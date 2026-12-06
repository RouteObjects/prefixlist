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

import Foundation

// Fixture adapter for the single-source, single-line records in LABA.rpsl; not an RPSL parser.
struct ASLabSnapshot: Sendable {
    private let replies: [String: String]

    func payload(for query: String) -> String? { replies[query] }

    static func load() throws -> Self {
        guard let file = Bundle.module.url(forResource: "LABA", withExtension: "rpsl", subdirectory: "Fixtures") else {
            throw FixtureError.missingResource
        }
        let source = try String(contentsOf: file, encoding: .utf8)
        var sets: [String: [String]] = [:]
        var asns: Set<String> = []
        var tokens: [String: [String]] = [:]

        for record in source.components(separatedBy: "\n\n") where !record.isEmpty {
            var fields: [String: String] = [:]
            for line in record.split(separator: "\n") {
                let pair = line.split(separator: ":", maxSplits: 1)
                guard pair.count == 2 else { throw FixtureError.malformedRecord(String(line)) }
                fields[String(pair[0])] = pair[1].trimmingCharacters(in: .whitespaces)
            }
            guard fields["source"] == "LABA" else { throw FixtureError.malformedRecord(record) }
            if let name = fields["as-set"], let members = fields["members"] {
                guard sets[name] == nil else { throw FixtureError.malformedRecord(record) }
                sets[name] = members.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            } else if let asn = fields["aut-num"] {
                asns.insert(asn)
            } else if let origin = fields["origin"], let prefix = fields["route"] {
                tokens["!g" + origin, default: []].append(prefix)
            } else if let origin = fields["origin"], let prefix = fields["route6"] {
                tokens["!6" + origin, default: []].append(prefix)
            } else if fields["person"] == nil && fields["mntner"] == nil {
                throw FixtureError.malformedRecord(record)
            }
        }

        func expand(_ member: String, ancestors: Set<String>) throws -> [String] {
            if asns.contains(member) { return [member] }
            guard let children = sets[member], !ancestors.contains(member) else {
                throw FixtureError.unknownOrCyclicMember(member)
            }
            // CHANGE: Keep duplicate paths: the public membership client, not this peer, normalizes the reply.
            return try children.flatMap { try expand($0, ancestors: ancestors.union([member])) }
        }
        tokens["!iAS-LAB,1"] = try expand("AS-LAB", ancestors: [])
        return Self(replies: tokens.mapValues { $0.joined(separator: " ") })
    }

    private enum FixtureError: Error {
        case missingResource
        case malformedRecord(String)
        case unknownOrCyclicMember(String)
    }
}
