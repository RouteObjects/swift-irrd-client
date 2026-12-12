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

import Foundation

// CHANGE: Both labs keep hand-written expectations separate from scripted replies.
package enum LabFixture: String {
    case asLab = "AS-LAB"
    case rsLab = "RS-LAB"

    package func expected(_ filename: String) throws -> Data {
        guard let directory = Bundle.module.url(forResource: rawValue, withExtension: nil) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: rawValue])
        }
        return try Data(contentsOf: directory.appendingPathComponent("expected").appendingPathComponent(filename))
    }
}
