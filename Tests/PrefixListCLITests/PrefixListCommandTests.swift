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

    @Test func bareSelectorsMatchOnlyTheirOwnLengthAndDeduplicate() throws {
        for (base, length, keyword) in [
            ("198.51.100.0/25", 25, "ip"), ("2001:db8:10::/48", 48, "ipv6"),
            ("0.0.0.0/0", 0, "ip"), ("::/0", 0, "ipv6"),
            ("192.0.2.7/32", 32, "ip"), ("2001:db8::7/128", 128, "ipv6"),
        ] {
            let duplicate = "\(base)^\(length)\r\n\(base)\n\(base)^\(length)-\(length)"
            for (vendor, expected) in [
                (Vendor.junos, "set policy-options route-filter-list CUSTOMERS \(base) exact\n"),
                (.iosXE, "\(keyword) prefix-list CUSTOMERS permit \(base)\n"),
            ] {
                #expect(try render([Data(base.utf8)], vendor: vendor, range: true) == expected)
                #expect(try render(duplicate.utf8.map { Data([$0]) }, vendor: vendor, range: true) == expected)
            }
        }
    }

    @Test func bareChildInheritsOnlyContiguousParentLengthsOnJunos() throws {
        for (parent, child, length, keyword) in [
            ("192.0.2.0/24", "192.0.2.0/25", 25, "ip"),
            ("2001:db8::/48", "2001:db8::/49", 49, "ipv6"),
        ] {
            let input = [Data("\(child)\n\(parent)^\(length + 1)\n".utf8)]
            let junos = "set policy-options route-filter-list CUSTOMERS "
            let ios = "\(keyword) prefix-list CUSTOMERS permit "
            #expect(
                try render(input, range: true)
                    == "\(junos)\(parent) prefix-length-range /\(length + 1)-/\(length + 1)\n"
                    + "\(junos)\(child) prefix-length-range /\(length)-/\(length + 1)\n")
            #expect(
                try render(input, vendor: .iosXE, range: true)
                    == "\(ios)\(parent) ge \(length + 1) le \(length + 1)\n\(ios)\(child)\n")
            let gap = [Data("\(parent)^\(length + 2)\n\(child)\n".utf8)]
            #expect(throws: (any Error).self) { try render(gap, range: true) }
            #expect(
                try render(gap, vendor: .iosXE, range: true)
                    == "\(ios)\(parent) ge \(length + 2) le \(length + 2)\n\(ios)\(child)\n")
        }
    }

    @Test func rangeBatchCombinesOverlapsAfterReadingAllRecords() throws {
        for (parent, child, length, keyword) in [
            ("192.0.2.0/24", "192.0.2.0/25", 24, "ip"),
            ("2001:db8::/120", "2001:db8::/121", 120, "ipv6"),
        ] {
            let inherited = "\(parent)^\(length + 2)-\(length + 3)"
            let local = "\(child)^\(length + 4)"
            let original = "\(inherited)\n\(local)\n"
            let shuffled = "\(local)\r\n\(inherited)\n\(local)"  // duplicate, CRLF, and unterminated final line
            let junos = "set policy-options route-filter-list CUSTOMERS "
            let ios = "\(keyword) prefix-list CUSTOMERS permit "
            for (vendor, expected) in [
                (
                    Vendor.junos,
                    "\(junos)\(parent) prefix-length-range /\(length + 2)-/\(length + 3)\n"
                        + "\(junos)\(child) prefix-length-range /\(length + 2)-/\(length + 4)\n"
                ),
                (
                    .iosXE,
                    "\(ios)\(parent) ge \(length + 2) le \(length + 3)\n"
                        + "\(ios)\(child) ge \(length + 4) le \(length + 4)\n"
                ),
            ] {
                #expect(try render([Data(original.utf8)], vendor: vendor, range: true) == expected)
                #expect(try render(shuffled.utf8.map { Data([$0]) }, vendor: vendor, range: true) == expected)
            }
        }
    }

    @Test func disjointBandsAtOneBaseDoNotEmitAnUnqualifiedJunosRule() throws {
        let batch = [Data("192.0.2.0/24^26\n192.0.2.0/25^28\n".utf8)]
        #expect(throws: (any Error).self) { try render(batch, range: true) }
        #expect(
            try render(batch, vendor: .iosXE, range: true)
                == "ip prefix-list CUSTOMERS permit 192.0.2.0/24 ge 26 le 26\n"
                + "ip prefix-list CUSTOMERS permit 192.0.2.0/25 ge 28 le 28\n")
    }

    @Test func lateRangeInputErrorsReportTheOffendingLine() {
        for (input, message) in [
            ("192.0.2.0/24^+\n192.0.2.0/25^28\n192.0.2.7/32^-", "stdin line 3: no more-specific"),
            ("2001:db8::/48^+\n2001:db8::/48^60-56", "stdin line 2: lower bound"),
            ("192.0.2.0/24^+\n2001:db8::/48^+", "stdin line 2: mixed address families"),
            ("2001:db8::/48^+\n192.0.2.0/24^+", "stdin line 2: mixed address families"),
            ("192.0.2.0/24^+\n192.0.2.1/24^+", "stdin line 2: expected an aligned"),
            ("192.0.2.0/24^+\n192.0.2.1/24", "stdin line 2: expected an aligned"),
            ("2001:db8::/48\n2001:db8::1/48", "stdin line 2: expected an aligned"),
            ("192.0.2.0/24\n2001:db8::/48^+", "stdin line 2: mixed address families"),
        ] {
            for vendor in [Vendor.junos, .iosXE] {
                do {
                    _ = try render([Data(input.utf8)], vendor: vendor, range: true)
                    Issue.record("Expected a validation error containing '\(message)'")
                } catch {
                    #expect(String(describing: error).contains(message))
                }
            }
        }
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
        "", "\n", "192.0.2.0", "2001:db8::", "192.0.2.1/24", "2001:db8::1/48", "192.0.2.0/024",
        "192.0.2.0/24^", "192.0.2.0/24^25-27^28-30", "192.0.2.0/24^+^26",
        "192.0.2.0/24^++", "192.0.2.0/24^--", "192.0.2.0/24^+25", "192.0.2.0/24^025", "192.0.2.0/24^٢٦",
        "192.0.2.0/24^23", "192.0.2.0/24^33", "2001:db8::/48^129", "192.0.2.0/24^99999999999999999999",
        "RS-CUSTOMERS^+", "2001:db8::1/48^-",
        "192.0.2.0/24^25-", "192.0.2.0/24^-27", "192.0.2.0/24^27-25", "192.0.2.0/24^23-27", "192.0.2.0/24^25-33",
        "192.0.2.1/24^25-27", "192.0.2.0^25-27", "192.0.2.0/24^025-27", "192.0.2.0/24^+25-27",
        "192.0.2.0/24^25-27 ", "192.0.2.0/24^25-٢٧", "192.0.2.0/24^25-99999999999999999999",
        "2001:db8::/48^64-129", "2001:db8::1/48^60-64",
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

        let selector = Data("0.0.0.0/0^+\n".utf8)
        #expect(try render([selector], range: true, bytes: selector.count, records: 1).contains("0.0.0.0/0"))
        #expect(throws: (any Error).self) { try render([selector], range: true, bytes: selector.count - 1) }
        #expect(throws: (any Error).self) { try render([selector, selector], range: true, records: 1) }

        enum ReadFailure: Error, Equatable { case interrupted }
        for range in [false, true] {
            var calls = 0
            #expect(throws: ReadFailure.interrupted) {
                try PrefixInput.render(name: .init("CUSTOMERS"), rpslRange: range) { _ in
                    calls += 1
                    if calls == 1 { return range ? selector : record }
                    throw ReadFailure.interrupted
                }
            }
        }
    }
}
