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
import Testing

@testable import PrefixListCLI

@Suite("prefixlist CLI")
struct PrefixListCommandTests {
    private func render(_ chunks: [Data], bytes: Int = 4096, records: Int = 32) throws -> String {
        var input = chunks.makeIterator()
        return try PrefixInput.render(name: .init("CUSTOMERS"), byteLimit: bytes, recordLimit: records) { _ in
            input.next()
        }
    }

    @Test func cliRequiresVendorAndName() throws {
        let command = try PrefixListCommand.parse(["--vendor", "junos", "--name", "CUSTOMERS"])
        #expect(command.name == "CUSTOMERS")
        for args in [
            [], ["--name", "C"], ["--vendor", "junos"], ["--vendor", "ios", "--name", "C"],
            ["--vendor", "junos", "--name", "C", "192.0.2.0/25"],
        ] {
            #expect(throws: (any Error).self) { try PrefixListCommand.parse(args) }
        }
    }

    @Test func preservesBothRegisteredAnnouncementsAtEverySplit() throws {
        let input = Data("192.0.2.128/25\r\n192.0.2.0/25\n192.0.2.128/25".utf8)
        let expected =
            "set policy-options prefix-list CUSTOMERS 192.0.2.0/25\n"
            + "set policy-options prefix-list CUSTOMERS 192.0.2.128/25\n"
        for split in 0...input.count {
            let chunks = [Data(input.prefix(split)), Data(input.dropFirst(split))].filter { !$0.isEmpty }
            #expect(try render(chunks) == expected)
        }
    }

    @Test func acceptsAlignedIPv6AndCanonicalizesSpelling() throws {
        #expect(
            try render([Data("2001:0DB8::/48\n2001:db8::/48\n".utf8)])
                == "set policy-options prefix-list CUSTOMERS 2001:db8::/48\n")
    }

    @Test(arguments: [
        "", "\n", "# comment\n", " 192.0.2.0/25\n", "192.0.2.0", "192.0.2.1/25",
        "192.0.2.0/33", "192.0.2.0/25^+", "192.0.2.0/25\nbad\n", "192.0.2.0/25\r",
        "2001:db8::1/48", "192.0.2.0/25\n2001:db8::/48\n", "2001:db8::/48\n192.0.2.0/25\n",
    ])
    func refusesInvalidOrEmptySnapshots(_ input: String) {
        #expect(throws: (any Error).self) { try render([Data(input.utf8)]) }
    }

    @Test func boundsInputAndPropagatesAReadFailure() throws {
        let record = Data("0.0.0.0/0\n".utf8)
        #expect(try render([record], bytes: record.count, records: 1).hasSuffix(" 0.0.0.0/0\n"))
        #expect(throws: (any Error).self) { try render([record], bytes: record.count - 1) }
        #expect(throws: (any Error).self) { try render([record, record], records: 1) }
        #expect(throws: (any Error).self) { try render([Data(repeating: 65, count: 65)]) }
        #expect(throws: (any Error).self) { try render([Data([255])]) }

        enum ReadFailure: Error, Equatable { case interrupted }
        var calls = 0
        #expect(throws: ReadFailure.interrupted) {
            try PrefixInput.render(name: .init("CUSTOMERS")) { _ in
                calls += 1
                if calls == 1 { return record }
                throw ReadFailure.interrupted
            }
        }
    }
}
