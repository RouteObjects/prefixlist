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

/// Defines a single selector or a named permit-only union. Does not enumerate subnets or attach a routing policy.
public enum RPSLRangeRenderer {
    /// Emits a Junos route-filter-list entry; a plain Junos prefix-list cannot carry bounds.
    public static func junos<F: IPAddressFamily>(name: PrefixListName, selector: NetworkPrefixRange<F>) -> String {
        let base = selector.network
        let low = selector.lowerPrefixLength
        let high = selector.upperPrefixLength
        let match =
            high == base.prefixLength ? "exact" : "prefix-length-range /\(low.intValue)-/\(high.intValue)"
        return "set policy-options route-filter-list \(name) \(base) \(match)\n"
    }

    /// Emits an IOS XE IPv4 permit entry for a new prefix list.
    public static func iosXE(name: PrefixListName, selector: NetworkPrefixRange<V4>) -> String {
        "ip prefix-list \(name) permit \(selector.network)\(iosBounds(selector))\n"
    }

    /// Emits an IOS XE IPv6 permit entry for a new prefix list.
    public static func iosXE(name: PrefixListName, selector: NetworkPrefixRange<V6>) -> String {
        "ipv6 prefix-list \(name) permit \(selector.network)\(iosBounds(selector))\n"
    }

    private static func iosBounds<F: IPAddressFamily>(_ selector: NetworkPrefixRange<F>) -> String {
        let low = selector.lowerPrefixLength
        let high = selector.upperPrefixLength
        // CHANGE: With neither qualifier IOS XE matches exactly; with just 'le' the lower
        // bound is the base length, and with just 'ge' the upper bound is the family width.
        if high == selector.network.prefixLength { return "" }
        if low == selector.network.prefixLength { return " le \(high.intValue)" }
        if high == .maximum { return " ge \(low.intValue)" }
        return " ge \(low.intValue) le \(high.intValue)"
    }
}
