// swift-tools-version: 6.2

//===----------------------------------------------------------------------===//
//
// This source file is part of the swift-irrd-client project.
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
    name: "swift-irrd-client",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "IRRdClient", targets: ["IRRdClient"])],
    dependencies: [
        .package(url: "https://github.com/RouteObjects/swift-cidr.git", .upToNextMinor(from: "0.11.0")),
        .package(url: "https://github.com/apple/swift-nio.git", .upToNextMajor(from: "2.100.0")),
    ],
    targets: [
        .target(
            name: "IRRdClient",
            dependencies: [
                .product(name: "CIDR", package: "swift-cidr"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
            ]
        ),
        // CHANGE: The scripted IRRd peer and its fixture are for local tests, not a library product.
        .target(
            name: "IRRdTestSupport",
            dependencies: [
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
            ],
            path: "Tests",
            exclude: ["IRRdClientTests", "IRRdOriginRouteClientTests"],
            sources: ["IRRdTestSupport"],
            resources: [.copy("Fixtures/AS-LAB"), .copy("Fixtures/RS-LAB")]
        ),
        .testTarget(
            name: "IRRdClientTests",
            dependencies: [
                "IRRdClient",
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOEmbedded", package: "swift-nio"),
            ]
        ),
        .testTarget(
            name: "IRRdOriginRouteClientTests",
            dependencies: ["IRRdClient", "IRRdTestSupport", .product(name: "CIDR", package: "swift-cidr")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
