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
    name: "prefixlist",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "PrefixListKit", targets: ["PrefixListKit"]),
        .executable(name: "prefixlist", targets: ["PrefixListExecutable"]),
    ],
    dependencies: [
        .package(url: "https://github.com/RouteObjects/swift-cidr.git", .upToNextMinor(from: "0.11.0")),
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.7.0"),
    ],
    targets: [
        .target(name: "PrefixListKit", dependencies: [.product(name: "CIDR", package: "swift-cidr")]),
        .target(
            name: "PrefixListCLI",
            dependencies: [
                "PrefixListKit", .product(name: "CIDR", package: "swift-cidr"),
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ]),
        .executableTarget(name: "PrefixListExecutable", dependencies: ["PrefixListCLI"]),
        .testTarget(
            name: "PrefixListKitTests", dependencies: ["PrefixListKit", .product(name: "CIDR", package: "swift-cidr")]),
        .testTarget(name: "PrefixListCLITests", dependencies: ["PrefixListCLI"]),
    ],
    swiftLanguageModes: [.v6]
)
