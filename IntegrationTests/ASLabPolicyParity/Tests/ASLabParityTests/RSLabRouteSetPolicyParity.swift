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
import IRRdClient
import PrefixListKit
import Testing

@Test("RS-LAB: one recursive lookup, both families, Junos and IOS XE")
func rsLabRouteSetPolicyParity() async throws {
    try await withLabPeer(LabSnapshot.load(.rsLab)) { port in
        let session = IRRdSessionConfiguration(
            host: "127.0.0.1", port: port, sources: ["LABA"], connectTimeout: .seconds(3), queryTimeout: .seconds(5))
        let client = IRRdRouteSetClient(configuration: session)
        let result = try await client.resolveRouteSet(RouteSetName("RS-LAB"))
        #expect(result.selectedSources == ["LABA"])

        // CHANGE: Pass both typed arrays directly to PrefixListKit. No CLI, text reparse or subnet expansion.
        let name = try PrefixListName("CUSTOMERS")
        let ipv4 = try RPSLSelectorList(name: name, selectors: result.ipv4Selectors)
        let ipv6 = try RPSLSelectorList(name: name, selectors: result.ipv6Selectors)
        #expect(ipv4.selectors == result.ipv4Selectors)
        #expect(ipv6.selectors == result.ipv6Selectors)
        try checkPolicy(ipv4, iosXE: RPSLRangeRenderer.iosXE(ipv4), oracle: "ipv4")
        try checkPolicy(ipv6, iosXE: RPSLRangeRenderer.iosXE(ipv6), oracle: "ipv6")
    }
}

private struct Expectations: Decodable {
    struct Selector: Decodable, Equatable {
        let base: String
        let minLength: Int
        let maxLength: Int
    }
    let selectors: [Selector]
    let matches: [String]
    let nonMatches: [String]
}

private func checkPolicy<F: IPAddressFamily>(_ list: RPSLSelectorList<F>, iosXE: String, oracle: String) throws {
    let file = try #require(
        Bundle.module.url(forResource: oracle, withExtension: "json", subdirectory: "Fixtures/RS-LAB/expected"))
    let expected = try JSONDecoder().decode(Expectations.self, from: Data(contentsOf: file))
    let selectors = list.selectors.map {
        Expectations.Selector(
            base: $0.network.description, minLength: $0.lowerPrefixLength.intValue,
            maxLength: $0.upperPrefixLength.intValue)
    }
    #expect(selectors == expected.selectors)
    try #require(expected.matches.count == 12 && expected.nonMatches.count == 14)

    let junos = try RenderedPolicy<F>(RPSLRangeRenderer.junos(list), .junos)
    let ios = try RenderedPolicy<F>(iosXE, .iosXE)
    for (cases, match) in [(expected.matches, true), (expected.nonMatches, false)] {
        for text in cases {
            let route = try #require(IPNetwork<F>(text))
            #expect(list.matches(route) == match, "Typed selector union: \(text)")
            #expect(junos.matches(route) == match, "Junos: \(text)")
            #expect(ios.matches(route) == match, "IOS XE: \(text)")
        }
    }
}
