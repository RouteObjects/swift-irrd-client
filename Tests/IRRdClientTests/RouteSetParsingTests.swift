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

@Suite("Route-set names and concrete announcement selectors")
struct RouteSetParsingTests {
    @Test
    func canonicalizesNamesAndBoundsTheHierarchy() throws {
        let name = try RouteSetName("as0:rs-lab:AS4294967295:Rs-Child_2:as42")
        #expect(name.description == "AS0:RS-LAB:AS4294967295:RS-CHILD_2:AS42")
        #expect(name == (try RouteSetName(name.value)))
        let boundary = "RS-" + String(repeating: "A", count: 252)
        #expect(try RouteSetName(boundary).value == boundary)
        #expect(throws: IRRdRouteSetClientError.invalidName) { try RouteSetName(boundary + "B") }
    }

    @Test(arguments: [
        "", "AS123", "AS123:AS42", "AS-LAB", "AS-LAB:RS-CHILD", "RS-", "rs-any", "AS1:RS-ANY:RS-LAB",
        "RS-LAB:AS00", "AS4294967296:RS-LAB", "RS-LAB:AS1.10", "RS-LAB:", "RS-LAB::RS-A", ":RS-LAB",
        "RS-A:RS-B:RS-C:RS-D:RS-E:RS-F", "LABA::RS-LAB", "LABA:RS-LAB", "RS-LAB^+", "RS-LAB,1", "RS-LAB_",
        " RS-LAB", "RS-LAB\t", "RS-LAB\r\n!q", "RS-L\u{00C4}B", "RS-\u{FF21}",
    ])
    func invalidName(_ text: String) {
        #expect(throws: IRRdRouteSetClientError.invalidName) { try RouteSetName(text) }
    }

    @Test
    func sameBaseKeepsDistinctBoundsAndCollapsesEquivalentPredicates() throws {
        let payload = """
            192.0.2.0/25^28 192.0.2.0/24^26-29 192.0.2.0/24^26-27 192.0.2.0/24^26
            192.0.2.0/24^26-26 192.0.2.0/24^24 192.0.2.0/24 192.0.2.0/24^25-32 192.0.2.0/24^-
            2001:0DB8::/32^32-128 2001:db8::/32^+ 2001:db8::/32 2001:db8::/32^32 2001:db8::/32^48
            """
        let result = try RouteSetMembers.parse(payload, maximumMemberTokens: 14, checkProgress: {})
        #expect(
            result.ipv4.map(\.description) == [
                "192.0.2.0/24^24", "192.0.2.0/24^-", "192.0.2.0/24^26", "192.0.2.0/24^26-27",
                "192.0.2.0/24^26-29", "192.0.2.0/25^28",
            ])
        #expect(result.ipv6.map(\.description) == ["2001:db8::/32^32", "2001:db8::/32^+", "2001:db8::/32^48"])
    }

    @Test
    func zeroAndHostLengthsStayBoundedWithoutEnumeration() throws {
        let input = "0.0.0.0/0^+\t::/0^128\r\n192.0.2.1/32\u{0B}2001:db8::1/128^+\u{0C}192.0.2.1/32^32"
        let result = try RouteSetMembers.parse(input, maximumMemberTokens: 5, checkProgress: {})
        #expect(result.ipv4.map(\.lowerPrefixLength.intValue) == [0, 32])
        #expect(result.ipv4.map(\.upperPrefixLength.intValue) == [32, 32])
        #expect(result.ipv6.map(\.lowerPrefixLength.intValue) == [128, 128])
        #expect(result.ipv6.map(\.upperPrefixLength.intValue) == [128, 128])
    }

    @Test(arguments: [
        "AS64496", "RS-CHILD", "RS-CHILD^+", "AS-LAB^24", "192.0.2.0", "2001:db8::", "192.0.2.1/24",
        "2001:db8::1/48^+", "192.000.2.0/24", "192.0.2.0/024", "192.0.2.0/24^", "^+", "192.0.2.0/24^+^26",
        "192.0.2.0/24^26-25", "192.0.2.0/24^23-25", "192.0.2.0/24^23", "192.0.2.0/24^024",
        "192.0.2.0/24^+25", "192.0.2.0/24^-25", "192.0.2.0/24^25-", "192.0.2.0/24^25-26-27",
        "192.0.2.0/24^33", "192.0.2.0/24^25-33", "192.0.2.1/32^-", "2001:db8::1/128^-",
        "2001:db8::/48^47", "2001:db8::/48^48-129", "2001:db8::/48^64-48", "2001:db8::/48^048",
        "192.0.2.0/24,::/0", "192.0.2.0/24\u{00A0}::/0", "::/0\u{0000}", "::/0^１２８",
        "::/0^" + String(repeating: "1", count: 4096),
    ])
    func rejectsMalformedAndSymbolicMembersAtTheirWirePosition(_ token: String) {
        #expect(throws: IRRdRouteSetClientError.invalidMember(position: 2)) {
            try RouteSetMembers.parse("::/0 \(token) 192.0.2.0/24", maximumMemberTokens: 3, checkProgress: {})
        }
    }

    @Test
    func checksProgressDuringScanning() {
        let input = String(repeating: " ", count: 4096) + "invalid"
        var checks = 0
        #expect(throws: CancellationError.self) {
            try RouteSetMembers.parse(input, maximumMemberTokens: 1) {
                checks += 1
                if checks > 1 { throw CancellationError() }
            }
        }
    }
}
