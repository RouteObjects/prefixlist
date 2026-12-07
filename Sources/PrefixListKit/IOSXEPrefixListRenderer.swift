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

/// Emits unqualified permit entries for an exact list. Does not attach or replace a policy.
public enum IOSXEPrefixListRenderer {
    public static func render(_ list: ExactPrefixList<V4>) -> String {
        render(list, keyword: "ip")
    }

    public static func render(_ list: ExactPrefixList<V6>) -> String {
        render(list, keyword: "ipv6")
    }

    private static func render<F: IPAddressFamily>(_ list: ExactPrefixList<F>, keyword: String) -> String {
        let statement = "\(keyword) prefix-list \(list.name) permit "
        var output = ""
        for prefix in list.prefixes {
            output += "\(statement)\(prefix)\n"
        }
        return output
    }
}
