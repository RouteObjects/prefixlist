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

extension RPSLRangeRenderer {
    /// Tool budget for generated entries, not a vendor platform-capacity claim.
    public static let defaultEntryLimit = 85_325

    /// Renders at most one continuous band per Junos base, or throws without returning a partial configuration.
    public static func junos<F: IPAddressFamily>(
        _ list: RPSLSelectorList<F>, entryLimit: Int = defaultEntryLimit
    ) throws -> String {
        var output = ""
        var emitted = 0
        var ancestors: [NetworkPrefixRange<F>] = []
        var i = 0
        while i < list.selectors.count {
            let base = list.selectors[i].network
            // CHANGE: Numeric base order visits parents before descendants. Pop completed subtrees
            // so a sibling never inherits the previous child's match lengths.
            while let parent = ancestors.last, !parent.network.contains(subnet: base) { ancestors.removeLast() }
            let inherited = ancestors.last.flatMap { parent -> ClosedRange<PrefixLength<F>>? in
                let low = max(base.prefixLength, parent.lowerPrefixLength)
                return low <= parent.upperPrefixLength ? low...parent.upperPrefixLength : nil
            }

            var bands: [ClosedRange<PrefixLength<F>>] = []
            if let inherited { bands.append(inherited) }
            repeat {
                let local = list.selectors[i]
                bands.append(local.lowerPrefixLength...local.upperPrefixLength)
                i += 1
            } while i < list.selectors.count && list.selectors[i].network == base

            // CHANGE: Junos checks the longest base first; it cannot be assumed to retry a parent.
            // Include inherited permissions here. Never turn two bands with a hole into their hull.
            bands.sort { $0.lowerBound < $1.lowerBound }
            let low = bands[0].lowerBound
            var high = bands[0].upperBound
            for band in bands.dropFirst() {
                guard band.lowerBound.intValue <= high.intValue + 1 else {
                    throw RPSLSelectorListError.unqualifiedJunosBands(base: base.description)
                }
                high = max(high, band.upperBound)
            }
            if low...high == inherited { continue }  // The closest emitted ancestor already covers this base.
            guard emitted < entryLimit else { throw RPSLSelectorListError.entryLimitExceeded(limit: entryLimit) }
            // Every merged endpoint came from a validated selector and was clipped to this base.
            let effective = NetworkPrefixRange(network: base, lowerPrefixLength: low, upperPrefixLength: high)!
            output += junos(name: list.name, selector: effective)
            ancestors.append(effective)
            emitted += 1
        }
        return output
    }

    /// Emits the union as distinct permit entries in a new IPv4 IOS XE prefix list.
    public static func iosXE(
        _ list: RPSLSelectorList<V4>, entryLimit: Int = defaultEntryLimit
    ) throws -> String {
        try iosXEList(list, entryLimit: entryLimit, render: iosXE(name:selector:))
    }

    /// Emits the union as distinct permit entries in a new IPv6 IOS XE prefix list.
    public static func iosXE(
        _ list: RPSLSelectorList<V6>, entryLimit: Int = defaultEntryLimit
    ) throws -> String {
        try iosXEList(list, entryLimit: entryLimit, render: iosXE(name:selector:))
    }

    private static func iosXEList<F: IPAddressFamily>(
        _ list: RPSLSelectorList<F>, entryLimit: Int, render: (PrefixListName, NetworkPrefixRange<F>) -> String
    ) throws -> String {
        guard list.selectors.count <= entryLimit else {
            throw RPSLSelectorListError.entryLimitExceeded(limit: entryLimit)
        }
        var output = ""
        for selector in list.selectors { output += render(list.name, selector) }
        return output
    }
}
