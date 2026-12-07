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
    private func render(
        _ chunks: [Data], vendor: Vendor = .junos, range: Bool = false, bytes: Int = 4096, records: Int = 32
    ) throws -> String {
        var input = chunks.makeIterator()
        return try PrefixInput.render(
            name: .init("CUSTOMERS"), vendor: vendor, rpslRange: range, byteLimit: bytes, recordLimit: records
        ) { _ in input.next() }
    }

    @Test func cliRequiresVendorAndName() throws {
        let command = try PrefixListCommand.parse(["--vendor", "junos", "--name", "CUSTOMERS"])
        #expect(command.name == "CUSTOMERS")
        #expect(!command.rpslRange)
        let ranged = try PrefixListCommand.parse(["--vendor", "ios-xe", "--name", "CUSTOMERS", "--rpsl-range"])
        #expect(ranged.rpslRange)
        #expect(ranged.vendor == .iosXE)
        for args in [
            [], ["--name", "C"], ["--vendor", "junos"], ["--vendor", "ios", "--name", "C"],
            ["--vendor", "junos", "--name", "C", "192.0.2.0/25"],
        ] {
            #expect(throws: (any Error).self) { try PrefixListCommand.parse(args) }
        }
    }

    @Test func explicitRangeModeAcceptsOneCompleteRecord() throws {
        let input = Data("192.0.2.0/24^25-27\r\n".utf8)
        for split in 0...input.count {
            let chunks = [Data(input.prefix(split)), Data(input.dropFirst(split))].filter { !$0.isEmpty }
            #expect(
                try render(chunks, range: true)
                    == "set policy-options route-filter-list CUSTOMERS 192.0.2.0/24 prefix-length-range /25-/27\n")
            #expect(
                try render(chunks, vendor: .iosXE, range: true)
                    == "ip prefix-list CUSTOMERS permit 192.0.2.0/24 ge 25 le 27\n")
        }

        let v6 = [Data("2001:0DB8::/48^60-64".utf8)]
        #expect(
            try render(v6, range: true)
                == "set policy-options route-filter-list CUSTOMERS 2001:db8::/48 prefix-length-range /60-/64\n")
        #expect(
            try render(v6, vendor: .iosXE, range: true)
                == "ipv6 prefix-list CUSTOMERS permit 2001:db8::/48 ge 60 le 64\n")
        #expect(throws: (any Error).self) { try render(v6) }
    }

    @Test func iosXEExactModeDoesNotBroadenRoutes() throws {
        let records = [Data("192.0.2.128/25\n192.0.2.0/25\n192.0.2.128/25\n".utf8)]
        #expect(
            try render(records, vendor: .iosXE)
                == "ip prefix-list CUSTOMERS permit 192.0.2.0/25\nip prefix-list CUSTOMERS permit 192.0.2.128/25\n")
        #expect(
            try render([Data("2001:db8::/48".utf8)], vendor: .iosXE)
                == "ipv6 prefix-list CUSTOMERS permit 2001:db8::/48\n")
    }

    @Test func shorthandAndBoundedSelectorsProduceIdenticalBytes() throws {
        for (base, length, width) in [
            ("192.0.2.0/24", 24, 32), ("2001:db8::/48", 48, 128),
            ("0.0.0.0/0", 0, 32), ("::/0", 0, 128),
        ] {
            for (suffix, bounded) in [
                ("+", "\(length)-\(width)"), ("-", "\(length + 1)-\(width)"),
                ("\(length)", "\(length)-\(length)"), ("\(length + 2)", "\(length + 2)-\(length + 2)"),
                ("\(width)", "\(width)-\(width)"),
            ] {
                let input = [Data("\(base)^\(suffix)\n".utf8)]
                for vendor in [Vendor.junos, .iosXE] {
                    let actual = try render(input, vendor: vendor, range: true)
                    let expected = try render([Data("\(base)^\(bounded)\n".utf8)], vendor: vendor, range: true)
                    #expect(Data(actual.utf8) == Data(expected.utf8), "\(vendor): \(base)^\(suffix)")
                    #expect(throws: (any Error).self) { try render(input, vendor: vendor) }
                }
            }
        }
    }

    @Test func hostInclusiveIsExactAndHostExclusiveHasNoRule() throws {
        for (base, width, keyword) in [("192.0.2.7/32", 32, "ip"), ("2001:db8::7/128", 128, "ipv6")] {
            let inclusive = [Data("\(base)^+".utf8)]
            #expect(
                try render(inclusive, range: true)
                    == "set policy-options route-filter-list CUSTOMERS \(base) exact\n")
            #expect(
                try render(inclusive, vendor: .iosXE, range: true)
                    == "\(keyword) prefix-list CUSTOMERS permit \(base)\n")
            for vendor in [Vendor.junos, .iosXE] {
                do {
                    _ = try render([Data("\(base)^-".utf8)], vendor: vendor, range: true)
                    Issue.record("\(vendor) returned configuration for the empty selector \(base)^-")
                } catch {
                    #expect(
                        String(describing: error).lowercased().contains(
                            "no more-specific announcement exists below /\(width)"))
                }
            }
        }
    }

    @Test(arguments: [
        "", "\n", "192.0.2.0/24", "192.0.2.0/24^", "192.0.2.0/24^25-27^28-30", "192.0.2.0/24^+^26",
        "192.0.2.0/24^++", "192.0.2.0/24^--", "192.0.2.0/24^+25", "192.0.2.0/24^025", "192.0.2.0/24^٢٦",
        "192.0.2.0/24^23", "192.0.2.0/24^33", "2001:db8::/48^129", "192.0.2.0/24^99999999999999999999",
        "RS-CUSTOMERS^+", "2001:db8::1/48^-", "192.0.2.0/24^+\n192.0.2.0/24^-\n",
        "192.0.2.0/24^25-", "192.0.2.0/24^-27", "192.0.2.0/24^27-25", "192.0.2.0/24^23-27", "192.0.2.0/24^25-33",
        "192.0.2.1/24^25-27", "192.0.2.0^25-27", "192.0.2.0/24^025-27", "192.0.2.0/24^+25-27",
        "192.0.2.0/24^25-27 ", "192.0.2.0/24^25-٢٧", "192.0.2.0/24^25-99999999999999999999",
        "2001:db8::/48^64-129", "2001:db8::1/48^60-64", "192.0.2.0/24^25-27\n192.0.2.0/24^25-27\n",
        "192.0.2.0/24^25-27\n2001:db8::/48\n", "192.0.2.0/24^25-27\n\n",
    ])
    func invalidRangesNeverReturnConfiguration(_ input: String) {
        #expect(throws: (any Error).self) { try render([Data(input.utf8)], range: true) }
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
