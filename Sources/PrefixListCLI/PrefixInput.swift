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

import ArgumentParser
import CIDR
import Foundation
import PrefixListKit

enum PrefixInput {
    private struct FamilyInput<F: IPAddressFamily> {
        var prefixes: [IPNetwork<F>] = []
        var selectors: [NetworkPrefixRange<F>] = []

        var isEmpty: Bool { prefixes.isEmpty && selectors.isEmpty }

        mutating func append(_ text: String, range: Bool, line: Int) throws {
            if range {
                selectors.append(try parseSelector(text, line: line))
            } else {
                prefixes.append(try aligned(text, line: line))
            }
        }
    }

    static func render(
        name: PrefixListName,
        vendor: Vendor = .junos,
        rpslRange: Bool = false,
        byteLimit: Int = 8 * 1024 * 1024,
        recordLimit: Int = 100_000,
        read: (Int) throws -> Data?
    ) throws -> String {
        var ipv4 = FamilyInput<V4>()
        var ipv6 = FamilyInput<V6>()
        var bytes = 0
        var records = 0
        var line: [UInt8] = []

        func finishLine() throws {
            records += 1
            guard records <= recordLimit else { throw ValidationError("stdin exceeds \(recordLimit) records.") }
            let text = String(decoding: line, as: UTF8.self)
            guard text.contains("/") else { throw ValidationError("stdin line \(records): expected a CIDR prefix.") }
            if text.contains(":") {
                guard ipv4.isEmpty else { throw ValidationError("stdin line \(records): mixed address families.") }
                try ipv6.append(text, range: rpslRange, line: records)
            } else {
                guard ipv6.isEmpty else { throw ValidationError("stdin line \(records): mixed address families.") }
                try ipv4.append(text, range: rpslRange, line: records)
            }
            line.removeAll(keepingCapacity: true)
        }

        while let chunk = try read(16 * 1024), !chunk.isEmpty {
            guard chunk.count <= byteLimit - bytes else { throw ValidationError("stdin exceeds \(byteLimit) bytes.") }
            bytes += chunk.count
            for byte in chunk {
                if byte == 10 {
                    if line.last == 13 { line.removeLast() }
                    try finishLine()
                } else {
                    guard byte < 128, line.count < 64 else {
                        throw ValidationError("stdin line \(records + 1): expected an ASCII CIDR prefix.")
                    }
                    line.append(byte)
                }
            }
        }
        if !line.isEmpty { try finishLine() }
        func output<F>(
            _ input: FamilyInput<F>, iosExact: (ExactPrefixList<F>) -> String,
            iosRanges: (RPSLSelectorList<F>) throws -> String
        ) throws -> String {
            if rpslRange {
                guard !input.isEmpty else {
                    throw ValidationError("--rpsl-range requires at least one concrete RPSL prefix selector on stdin.")
                }
                // CHANGE: Compile the complete union once. Rendering individual lines could shadow a
                // broader Junos rule; a later parse or compiler error must not leak partial configuration.
                let list = try RPSLSelectorList(name: name, selectors: input.selectors)
                switch vendor {
                case .junos: return try RPSLRangeRenderer.junos(list)
                case .iosXE: return try iosRanges(list)
                }
            }
            let list = try ExactPrefixList(name: name, prefixes: input.prefixes)
            switch vendor {
            case .junos: return JunosPrefixListRenderer.render(list)
            case .iosXE: return iosExact(list)
            }
        }
        if !ipv6.isEmpty {
            return try output(ipv6, iosExact: IOSXEPrefixListRenderer.render) { try RPSLRangeRenderer.iosXE($0) }
        }
        return try output(ipv4, iosExact: IOSXEPrefixListRenderer.render) { try RPSLRangeRenderer.iosXE($0) }
    }

    private static func parseSelector<F: IPAddressFamily>(_ text: String, line: Int) throws -> NetworkPrefixRange<F> {
        let parts = text.split(separator: "^", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), parts[0].contains("/") else {
            throw ValidationError(
                "stdin line \(line): expected an aligned CIDR optionally followed by ^+, ^-, ^n, or ^n-m.")
        }
        let base: IPNetwork<F> = try aligned(String(parts[0]), line: line)

        func length(_ token: Substring) throws -> Int {
            guard let n = PrefixLength<F>(String(token)) else {
                throw ValidationError(
                    "stdin line \(line): expected an unpadded decimal prefix length in 0...\(F.bitWidth).")
            }
            return n.intValue
        }

        let range: NetworkPrefixRange<F>?
        switch parts.dropFirst().first {
        case nil:
            // CHANGE: irrresolve emits bare CIDRs for exact matches. Use the base's own
            // length in the same union as caret selectors. A trailing caret is not bare.
            range = base.exactly(base.prefixLength.intValue)
        case "+": return base^+
        case "-":
            guard let descendants = base^- else {
                throw ValidationError(
                    "stdin line \(line): no more-specific announcement exists below /\(base.prefixLength).")
            }
            return descendants
        case .some(let suffix):
            if let dash = suffix.firstIndex(of: "-") {
                let lower = try length(suffix[..<dash])
                let upper = try length(suffix.suffix(from: suffix.index(after: dash)))
                // CHANGE: Reject reversed bounds before constructing a Swift ClosedRange, which would trap.
                guard lower <= upper else {
                    throw ValidationError("stdin line \(line): lower bound exceeds upper bound.")
                }
                range = base ^ (lower...upper)
            } else {
                range = base ^ (try length(suffix))
            }
        }
        guard let range else {
            throw ValidationError(
                "stdin line \(line): selected length must not be shorter than the base /\(base.prefixLength).")
        }
        return range
    }

    private static func aligned<F: IPAddressFamily>(_ text: String, line: Int) throws -> IPNetwork<F> {
        // CHANGE: Parse the address with its length before projecting to a network. A direct
        // IPNetwork initializer would silently turn a host-with-prefix into a different policy operand.
        guard let address = IPAddress<F>(text, policy: .strict), address.address == address.network.prefix else {
            throw ValidationError("stdin line \(line): expected an aligned CIDR prefix (no host bits).")
        }
        return address.network
    }
}
