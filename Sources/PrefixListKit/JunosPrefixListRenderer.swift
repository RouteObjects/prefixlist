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

/// Produces Junos `set` statements for a list definition only. Does not attach, replace, or deploy a policy.
public enum JunosPrefixListRenderer {
    /// Emits one line per exact entry with a terminal LF. Intended for a new list, not reconciliation.
    public static func render<Family: IPAddressFamily>(_ list: ExactPrefixList<Family>) -> String {
        let statement = "set policy-options prefix-list \(list.name) "
        var output = ""
        for prefix in list.prefixes {
            output += "\(statement)\(prefix)\n"
        }
        return output
    }
}
