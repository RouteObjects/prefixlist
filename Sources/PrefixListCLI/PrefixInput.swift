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
    static func render(
        name: PrefixListName,
        vendor: Vendor = .junos,
        rpslRange: Bool = false,
        byteLimit: Int = 8 * 1024 * 1024,
        recordLimit: Int = 100_000,
        read: (Int) throws -> Data?
    ) throws -> String {
        var ipv4: [IPv4Network] = []
        var ipv6: [IPv6Network] = []
        var rangeOutput: String?
        var bytes = 0
        var records = 0
        var line: [UInt8] = []

        func finishLine() throws {
            records += 1
            guard records <= recordLimit else { throw ValidationError("stdin exceeds \(recordLimit) records.") }
            let text = String(decoding: line, as: UTF8.self)
            guard text.contains("/") else { throw ValidationError("stdin line \(records): expected a CIDR prefix.") }
            if rpslRange {
                // CHANGE: Keep exact snapshots and selectors separate; never treat the base as an exact entry.
                guard records == 1 else { throw ValidationError("--rpsl-range accepts exactly one stdin record.") }
                rangeOutput = try renderRange(text, name: name, vendor: vendor)
            } else if text.contains(":") {
                guard ipv4.isEmpty else { throw ValidationError("stdin line \(records): mixed address families.") }
                ipv6.append(try aligned(text, line: records))
            } else {
                guard ipv6.isEmpty else { throw ValidationError("stdin line \(records): mixed address families.") }
                ipv4.append(try aligned(text, line: records))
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
        if rpslRange {
            guard let rangeOutput else {
                throw ValidationError("--rpsl-range requires one concrete RPSL prefix selector on stdin.")
            }
            return rangeOutput
        }

        func exact<F>(_ prefixes: [IPNetwork<F>]) throws -> ExactPrefixList<F> {
            try ExactPrefixList(name: name, prefixes: prefixes)
        }
        switch (vendor, ipv6.isEmpty) {
        case (.junos, true): return JunosPrefixListRenderer.render(try exact(ipv4))
        case (.junos, false): return JunosPrefixListRenderer.render(try exact(ipv6))
        case (.iosXE, true): return IOSXEPrefixListRenderer.render(try exact(ipv4))
        case (.iosXE, false): return IOSXEPrefixListRenderer.render(try exact(ipv6))
        }
    }

    private static func renderRange(_ text: String, name: PrefixListName, vendor: Vendor) throws -> String {
        let parts = text.split(separator: "^", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].contains("/") else {
            throw ValidationError("stdin line 1: expected an aligned CIDR followed by ^+, ^-, ^n, or ^n-m.")
        }
        func range<F: IPAddressFamily>(_: F.Type) throws -> NetworkPrefixRange<F> {
            let base: IPNetwork<F> = try aligned(String(parts[0]), line: 1)
            return try selector(on: base, suffix: parts[1])
        }
        switch (vendor, parts[0].contains(":")) {
        case (.junos, false): return RPSLRangeRenderer.junos(name: name, selector: try range(V4.self))
        case (.junos, true): return RPSLRangeRenderer.junos(name: name, selector: try range(V6.self))
        case (.iosXE, false): return RPSLRangeRenderer.iosXE(name: name, selector: try range(V4.self))
        case (.iosXE, true): return RPSLRangeRenderer.iosXE(name: name, selector: try range(V6.self))
        }
    }

    private static func selector<F: IPAddressFamily>(
        on base: IPNetwork<F>, suffix: Substring
    ) throws -> NetworkPrefixRange<F> {
        // CHANGE: Parse only the operator spelling here; swift-cidr defines which announcements it selects.
        switch suffix {
        case "+": return base^+
        case "-":
            guard let range = base^- else {
                throw ValidationError("stdin line 1: no more-specific announcement exists below /\(base.prefixLength).")
            }
            return range
        default: break
        }

        func length(_ token: Substring) throws -> Int {
            guard let n = PrefixLength<F>(String(token)) else {
                throw ValidationError("stdin line 1: expected an unpadded decimal prefix length in 0...\(F.bitWidth).")
            }
            return n.intValue
        }

        let range: NetworkPrefixRange<F>?
        if let dash = suffix.firstIndex(of: "-") {
            let lower = try length(suffix[..<dash])
            let upper = try length(suffix.suffix(from: suffix.index(after: dash)))
            // CHANGE: Reject reversed bounds before constructing a Swift ClosedRange, which would trap.
            guard lower <= upper else { throw ValidationError("stdin line 1: lower bound exceeds upper bound.") }
            range = base ^ (lower...upper)
        } else {
            range = base ^ (try length(suffix))
        }
        guard let range else {
            throw ValidationError(
                "stdin line 1: selected length must not be shorter than the base /\(base.prefixLength).")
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
