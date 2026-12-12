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

import CIDR

enum ASSetMembers {
    /// A terminal member or ASN name component: uppercase AS followed by canonical UInt32 decimal.
    static func canonicalASN<Bytes: Collection>(_ bytes: Bytes) -> AutonomousSystemNumber?
    where Bytes.Element == UInt8 {
        guard bytes.starts(with: "AS".utf8) else { return nil }
        let digits = bytes.dropFirst(2)
        guard let first = digits.first, digits.count <= 10,
            first != UInt8(ascii: "0") || digits.count == 1
        else { return nil }
        // CHANGE: The wire profile owns the prefix and padding rules; swift-cidr owns
        // decimal ASN parsing, including rejecting non-ASCII digits and overflow.
        return AutonomousSystemNumber(String(decoding: digits, as: UTF8.self))
    }

    static func parse(
        _ payload: String,
        maximumMemberTokens: Int,
        checkProgress: () throws -> Void
    ) throws -> [AutonomousSystemNumber] {
        var members = Set<AutonomousSystemNumber>()
        try scanSetMembers(
            payload,
            maximumMemberTokens: maximumMemberTokens,
            maximumTokenBytes: 12,  // AS plus at most ten decimal digits.
            limitError: IRRdASSetClientError.memberLimitExceeded(limit: maximumMemberTokens),
            invalidMember: IRRdASSetClientError.invalidMember(position:),
            checkProgress: checkProgress
        ) { token in
            guard let member = canonicalASN(token) else { return false }
            members.insert(member)
            return true
        }
        return try sortedSetMembers(members, checkProgress: checkProgress, by: <)
    }
}
