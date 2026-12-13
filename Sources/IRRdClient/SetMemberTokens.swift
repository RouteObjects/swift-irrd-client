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

// CHANGE: Bound work on the original wire bytes, before allocating strings or
// deduplicating either kind of member. Only ASCII whitespace separates tokens.
func scanSetMembers(
    _ payload: String,
    maximumMemberTokens: Int,
    maximumTokenBytes: Int,
    limitError: any Error,
    invalidMember: (Int) -> any Error,
    checkProgress: () throws -> Void,
    consume: (Substring.UTF8View) -> Bool
) throws {
    try checkProgress()
    let bytes = payload.utf8
    var tokenCount = 0
    var cursor = bytes.startIndex
    var work = 0

    func advance() throws {
        bytes.formIndex(after: &cursor)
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
            try advance()
            continue
        }
        guard tokenCount < maximumMemberTokens else { throw limitError }
        tokenCount += 1
        let start = cursor
        var length = 0
        while cursor != bytes.endIndex, !isWhitespace(bytes[cursor]) {
            guard length < maximumTokenBytes else { throw invalidMember(tokenCount) }
            length += 1
            try advance()
        }
        guard consume(bytes[start..<cursor]) else { throw invalidMember(tokenCount) }
    }
}

// CHANGE: Sorting a large valid reply is part of the operation deadline too.
func sortedSetMembers<Member>(
    _ members: Set<Member>,
    checkProgress: () throws -> Void,
    by precedes: (Member, Member) -> Bool
) throws -> [Member] {
    try checkProgress()
    var comparisons = 0
    let result = try members.sorted { lhs, rhs in
        comparisons += 1
        if comparisons == 1024 {
            comparisons = 0
            try checkProgress()
        }
        return precedes(lhs, rhs)
    }
    try checkProgress()
    return result
}
