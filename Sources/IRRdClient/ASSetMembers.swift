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
        try checkProgress()
        let bytes = payload.utf8
        var members = Set<AutonomousSystemNumber>()
        var tokenCount = 0
        var cursor = bytes.startIndex

        // CHANGE: Scan in place; split would allocate for every token before checking
        // the work budget, even when every token represents the same ASN.
        var work = 0
        func checkpoint() throws {
            work += 1
            if work == 1024 {
                work = 0
                try checkProgress()
            }
        }
        func isWhitespace(_ byte: UInt8) -> Bool {
            byte == 32 || (9...13).contains(byte)
        }
        while cursor != bytes.endIndex {
            if isWhitespace(bytes[cursor]) {
                bytes.formIndex(after: &cursor)
                try checkpoint()
                continue
            }
            guard tokenCount < maximumMemberTokens else {
                throw IRRdASSetClientError.memberLimitExceeded(limit: maximumMemberTokens)
            }
            tokenCount += 1
            let start = cursor
            var length = 0
            while cursor != bytes.endIndex, !isWhitespace(bytes[cursor]) {
                // No valid token is longer than AS plus ten decimal digits.
                guard length < 12 else { throw IRRdASSetClientError.invalidMember(position: tokenCount) }
                length += 1
                bytes.formIndex(after: &cursor)
                try checkpoint()
            }
            guard let member = canonicalASN(bytes[start..<cursor]) else {
                throw IRRdASSetClientError.invalidMember(position: tokenCount)
            }
            members.insert(member)
        }

        // CHANGE: Large but valid replies can spend significant time sorting after the
        // last network read. Use the same cancellation/deadline checks during this work.
        try checkProgress()
        let result = try members.sorted { lhs, rhs in
            try checkpoint()
            return lhs < rhs
        }
        try checkProgress()
        return result
    }
}
