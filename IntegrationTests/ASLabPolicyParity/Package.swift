// swift-tools-version: 6.2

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

import PackageDescription

let package = Package(
    name: "ASLabPolicyParity",
    platforms: [.macOS(.v15)],
    dependencies: [
        // CHANGE: This test package consumes the local renderer. Neither shipping library depends on the other.
        .package(name: "prefixlist", path: "../.."),
        // CHANGE: Test both set APIs from a clean checkout without a sibling IRRdClient repository.
        .package(url: "https://github.com/RouteObjects/swift-irrd-client.git", .upToNextMinor(from: "0.3.0")),
        .package(url: "https://github.com/RouteObjects/swift-cidr.git", .upToNextMinor(from: "0.11.0")),
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.100.0"),
    ],
    targets: [
        .testTarget(
            name: "ASLabParityTests",
            dependencies: [
                .product(name: "IRRdClient", package: "swift-irrd-client"),
                .product(name: "PrefixListKit", package: "prefixlist"),
                .product(name: "CIDR", package: "swift-cidr"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
            ],
            resources: [.copy("Fixtures")]
        )
    ],
    swiftLanguageModes: [.v6]
)
