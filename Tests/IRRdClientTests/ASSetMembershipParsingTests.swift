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

import Testing

@testable import IRRdClient

@Suite("AS-set names and compact terminal membership")
struct ASSetMembershipParsingTests {
    @Test
    func canonicalizesAndBoundsNames() throws {
        let name = try ASSetName("as0:as-lab:As4294967295:As-Child_2:as42")
        #expect(name.value == "AS0:AS-LAB:AS4294967295:AS-CHILD_2:AS42")
        #expect(name == (try ASSetName(name.value)))
        let boundary = "AS-" + String(repeating: "A", count: 252)
        #expect(try ASSetName(boundary).value == boundary)
        #expect(throws: IRRdASSetClientError.invalidName) { try ASSetName(boundary + "B") }
    }

    @Test(arguments: [
        "", "AS0", "AS123:AS42", "RS-LAB", "AS-LAB:RS-CHILD", "AS-", "as-any",
        "as0:as-any:as-lab", "AS-LAB:AS00", "AS-LAB:AS4294967296", "AS1.10:AS-LAB",
        "AS-LAB:", ":AS-LAB", "AS-LAB::AS-A", "AS-A:AS-B:AS-C:AS-D:AS-E:AS-F",
        "LABA::AS-LAB", "LABA:AS-LAB", "AS-LAB^+", "AS-LAB,1", "AS-LAB_", "AS-LAB-",
        " AS-LAB", "AS-LAB\t", "AS-LAB\r\n!q", "AS-L\u{00C4}B", "AS-\u{FF21}",
    ])
    func rejectsInvalidNames(_ text: String) {
        #expect(throws: IRRdASSetClientError.invalidName) { try ASSetName(text) }
    }

    @Test
    func sortsDistinctMembersNumericallyAndPreservesAllValidASNValues() throws {
        let input = "\tAS4294967295 AS65536\nAS10\r\nAS2\u{0B}AS0\u{0C}AS2 AS10 "
        let members = try ASSetMembers.parse(input, maximumMemberTokens: 7, checkProgress: {})
        #expect(members.map(\.rawValue) == [0, 2, 10, 65_536, UInt32.max])
    }

    @Test(arguments: ["", " \t\n\r\u{0B}\u{0C}"])
    func emptyPayloadHasNoMembers(_ text: String) throws {
        #expect(try ASSetMembers.parse(text, maximumMemberTokens: 1, checkProgress: {}).isEmpty)
    }

    @Test(arguments: [
        "as1", "As1", "1", "AS", "AS00", "AS01", "AS-1", "AS+1", "AS4294967296", "AS1.2",
        "AS2x", "AS-LAB", "2001:db8::/32", "AS1,AS2", "AS\u{FF12}", "AS1\u{00A0}AS2",
        "AS1\u{0085}AS2", "AS1\u{0000}", "AS" + String(repeating: "1", count: 4096),
    ])
    func rejectsWholeReplyAtOneBasedInvalidTokenPosition(_ token: String) {
        #expect(throws: IRRdASSetClientError.invalidMember(position: 2)) {
            try ASSetMembers.parse("AS42 \(token) AS7", maximumMemberTokens: 3, checkProgress: {})
        }
    }

    @Test
    func countsDuplicatesBeforeDeduplication() throws {
        let input = "AS1 AS1 AS1"
        let members = try ASSetMembers.parse(input, maximumMemberTokens: 3, checkProgress: {})
        #expect(members.map(\.rawValue) == [1])
        #expect(throws: IRRdASSetClientError.memberLimitExceeded(limit: 2)) {
            try ASSetMembers.parse(input, maximumMemberTokens: 2, checkProgress: {})
        }
    }

    @Test
    func checksForCancellationDuringLongRunsOfWhitespace() {
        // A late malformed token distinguishes early cancellation from checking only
        // after all tokens have been scanned. No timing or scheduler is involved.
        let input = String(repeating: " ", count: 16_384) + "invalid"
        var checks = 0
        #expect(throws: CancellationError.self) {
            try ASSetMembers.parse(input, maximumMemberTokens: 1) {
                checks += 1
                if checks > 1 { throw CancellationError() }
            }
        }
    }
}
