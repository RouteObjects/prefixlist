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
        name: JunosPrefixListName,
        byteLimit: Int = 8 * 1024 * 1024,
        recordLimit: Int = 100_000,
        read: (Int) throws -> Data?
    ) throws -> String {
        var ipv4: [IPv4Network] = []
        var ipv6: [IPv6Network] = []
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
        if !ipv6.isEmpty {
            return JunosPrefixListRenderer.render(try ExactPrefixList(name: name, prefixes: ipv6))
        }
        return JunosPrefixListRenderer.render(try ExactPrefixList(name: name, prefixes: ipv4))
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
