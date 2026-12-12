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
import IRRdClient
import PrefixListKit
import Testing

enum ParityFamily: CaseIterable { case ipv4, ipv6 }

@Test("AS-LAB: Junos exact lists match only the registered announcements", arguments: ParityFamily.allCases)
func asLabJunosExactPrefixListParity(_ family: ParityFamily) async throws {
    try await withLabPeer(LabSnapshot.load(.asLab)) { port in
        let session = IRRdSessionConfiguration(
            host: "127.0.0.1", port: port, sources: ["LABA"], connectTimeout: .seconds(3), queryTimeout: .seconds(5))
        let membership = try await IRRdASSetClient(configuration: session).resolveASSet(ASSetName("AS-LAB"))
        #expect(membership.selectedSources == ["LABA"])
        #expect(membership.members.map(\.rawValue) == [64496, 64497])

        let origins = IRRdOriginRouteClient(configuration: session)
        switch family {
        case .ipv4:
            let routes = try await origins.ipv4Routes(for: membership.members)
            try checkExactList(
                routes,
                byOrigin: [["192.0.2.0/25", "192.0.2.128/25"], ["192.0.2.0/25"]],
                matching: ["192.0.2.0/25", "192.0.2.128/25"],
                notMatching: ["192.0.2.0/24", "192.0.2.0/26"]
            )
        case .ipv6:
            let routes = try await origins.ipv6Routes(for: membership.members)
            try checkExactList(
                routes,
                byOrigin: [["2001:db8::/48"], ["2001:db8:1::/48"]],
                matching: ["2001:db8::/48", "2001:db8:1::/48"],
                notMatching: ["2001:db8::/47", "2001:db8::/49"]
            )
        }
    }
}

private func checkExactList<F: IPAddressFamily>(
    _ routes: [ASOriginIPRoutes<F>], byOrigin: [[String]], matching: [String], notMatching: [String]
) throws {
    #expect(routes.map(\.asn.rawValue) == [64496, 64497])
    #expect(routes.map { $0.prefixes.map(\.description) } == byOrigin)

    // CHANGE: Drop origin attribution only at the named-list boundary. Handoff is typed:
    // no CIDR reparse, CLI, address-cover aggregation, or hand-written deduplication.
    let list = try ExactPrefixList(name: JunosPrefixListName("CUSTOMERS"), prefixes: routes.flatMap(\.prefixes))
    for literal in matching {
        let announcement = try #require(IPNetwork<F>(literal))
        #expect(list.matches(announcement), "Expected an exact match for \(literal)")
    }
    for literal in notMatching {
        let announcement = try #require(IPNetwork<F>(literal))
        #expect(!list.matches(announcement), "Unlisted announcement matched: \(literal)")
    }

    // Same independent oracle as the shell acceptance test, not prefixes read back from the list.
    let expected = matching.map { "set policy-options prefix-list CUSTOMERS \($0)\n" }.joined()
    #expect(Array(JunosPrefixListRenderer.render(list).utf8) == Array(expected.utf8))
}
