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

/// A case-insensitive AS-set name in the client's strict ASCII input profile.
///
/// Names contain one to five colon-separated components, at least one of which
/// is an `AS-` name. Other components must be AS-prefixed canonical asplain
/// numbers. Wildcards, source qualifiers and route-sets are not accepted.
public struct ASSetName: Hashable, Sendable, CustomStringConvertible {
    let key: IRRdSetKey

    /// The uppercase spelling used on the wire.
    public var value: String { key.value }

    public var description: String { value }

    /// Validates a root name before it can be submitted to an IRRd session.
    public init(_ text: String) throws {
        guard let key = IRRdSetKey(text, setPrefix: "AS-") else { throw IRRdASSetClientError.invalidName }
        self.key = key
    }
}
