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
import Foundation
import PrefixListKit

enum Vendor: String, ExpressibleByArgument {
    case junos
    case iosXE = "ios-xe"
}

package struct PrefixListCommand: ParsableCommand {
    package static let configuration = CommandConfiguration(
        commandName: "prefixlist",
        abstract: "Render a named Junos or Cisco IOS XE route match from standard input.",
        discussion:
            "By default, supply one aligned route prefix per line, all of one family, for exact matching. No aggregation.",
        version: "0.1.0-dev"
    )

    @Option(help: "Configuration syntax: junos or ios-xe.")
    var vendor: Vendor

    @Option(help: "List name: 1–63 ASCII letters, digits, hyphens or underscores; start with a letter.")
    var name: String

    @Flag(help: "Match any selector, one per line, all of one family. Use an exact CIDR or append ^+, ^-, ^n, or ^n-m.")
    var rpslRange = false

    package init() {}

    package mutating func run() throws {
        let name = try PrefixListName(name)
        let output = try PrefixInput.render(name: name, vendor: vendor, rpslRange: rpslRange) {
            try FileHandle.standardInput.read(upToCount: $0)
        }
        // CHANGE: Emit nothing until every input record and the complete named list have been validated.
        try FileHandle.standardOutput.write(contentsOf: Data(output.utf8))
    }
}
