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
import Foundation
import IRRdClient
import IRRdTestSupport
import Testing

@Suite("IRRd route-set resolution over loopback")
struct RouteSetIntegrationTests {
    @Test("One recursive query preserves both families and all RS-LAB announcement predicates")
    func recursiveRSLab() async throws {
        // CHANGE: Script the reply independently of the expected files. Shuffle both
        // families and keep duplicate paths so the client must normalize the answer.
        let payload = """
            203.0.113.128/26^- 2001:db8:30::/48^- 198.51.100.0/25 2001:DB8:10::/48
            2001:db8::/49^52 192.0.2.0/25^28 2001:db8:20::/48^+ 203.0.113.0/26^+
            198.51.100.128/25^27 198.51.100.0/25 2001:db8:10::/48 2001:db8:2::/48^56
            2001:0DB8:0000:0000:0000:0000:0000:0000/48^50-51 192.0.2.0/24^26-27
            """
        try await withServer(.membershipPayload(payload)) { server in
            let config = IRRdSessionConfiguration(host: " 127.0.0.1 ", port: server.port, sources: ["laba"])
            let client = IRRdRouteSetClient(configuration: config)
            let result: RouteSetResolution = try await client.resolveRouteSet(RouteSetName("rs-lab"))
            #expect(result.name.value == "RS-LAB")
            #expect(result.host == "127.0.0.1")
            #expect(result.port == server.port)
            #expect(result.selectedSources == ["LABA"])
            try verify(result.ipv4Selectors, against: "ipv4")
            try verify(result.ipv6Selectors, against: "ipv6")
            #expect(await server.connectionClosed.wait(timeout: .seconds(2)))
            #expect(server.commands.snapshot() == ["!!", "!n irrresolve", "!s-lc", "!sLABA", "!iRS-LAB,1", "!q"])
        }
    }

    private struct Oracle: Decodable {
        struct Selector: Decodable, Equatable {
            let base: String
            let minLength: Int
            let maxLength: Int
        }
        let selectors: [Selector]
        let matches: [String]
        let nonMatches: [String]
    }

    private func verify<F: IPAddressFamily>(_ selectors: [NetworkPrefixRange<F>], against stem: String) throws {
        let oracle = try JSONDecoder().decode(Oracle.self, from: LabFixture.rsLab.expected(stem + ".json"))
        let rows = selectors.map {
            Oracle.Selector(
                base: $0.network.description,
                minLength: $0.lowerPrefixLength.intValue,
                maxLength: $0.upperPrefixLength.intValue)
        }
        #expect(rows == oracle.selectors)

        // The fixture spells exact matches as bare CIDRs, including host routes.
        let raw = selectors.map { selector in
            let exact = selector.upperPrefixLength == selector.network.prefixLength
            return (exact ? selector.network.description : selector.description) + "\n"
        }.joined()
        let expected = try LabFixture.rsLab.expected(stem + ".txt")
        #expect(Data(raw.utf8) == expected)

        for (candidates, expectedMatch) in [(oracle.matches, true), (oracle.nonMatches, false)] {
            for text in candidates {
                let route = try #require(IPNetwork<F>(text, policy: .strict))
                try #require(route.description == text)
                let matches = selectors.contains { $0.contains(route) }
                #expect(matches == expectedMatch, "RS-LAB: \(text)")
            }
        }
    }

    @Test("An absent family stays empty", arguments: ["192.0.2.0/24", "2001:db8::/48"])
    func singleFamily(_ member: String) async throws {
        try await withServer(.membershipPayload(member)) { server in
            let result = try await server.routeSetClient().resolveRouteSet(RouteSetName("RS-LAB"))
            #expect(result.ipv4Selectors.count == (member == "192.0.2.0/24" ? 1 : 0))
            #expect(result.ipv6Selectors.count == (member == "2001:db8::/48" ? 1 : 0))
            #expect(result.selectedSources == ["DEFAULT", "ALT"])
        }
    }

    @Test("Empty and not-found are both successful empty results", arguments: ["C", "D"])
    func emptyResponse(_ status: String) async throws {
        try await withServer(.membershipStatus(status)) { server in
            let result = try await server.routeSetClient(maximumMemberTokens: 0).resolveRouteSet(RouteSetName("RS-LAB"))
            #expect(result.ipv4Selectors.isEmpty && result.ipv6Selectors.isEmpty)
            #expect(result.selectedSources == ["DEFAULT", "ALT"])
        }
    }

    @Test("One invalid token rejects both families", arguments: ["2001:db8::/48^129", "192.0.2.1/24", "RS-OTHER"])
    func invalidMember(_ member: String) async throws {
        try await withServer(.membershipPayload("192.0.2.0/24 2001:db8::/48 \(member)")) { server in
            await #expect(throws: IRRdRouteSetClientError.invalidMember(position: 3)) {
                try await server.routeSetClient().resolveRouteSet(RouteSetName("RS-LAB"))
            }
            #expect(await server.connectionClosed.wait(timeout: .seconds(2)))
        }
    }

    @Test("One wire budget includes duplicates and both families")
    func tokenBudget() async throws {
        try await withServer(.membershipPayload("192.0.2.0/24 2001:db8::/48 192.0.2.0/24")) { server in
            await #expect(throws: IRRdRouteSetClientError.memberLimitExceeded(limit: 2)) {
                try await server.routeSetClient(maximumMemberTokens: 2).resolveRouteSet(RouteSetName("RS-LAB"))
            }
        }
    }

    @Test("Server rejection preserves the session error")
    func rejection() async throws {
        try await withServer(.membershipStatus("F fixture rejected request")) { server in
            await #expect(throws: IRRdSessionError.serverFailure("fixture rejected request")) {
                try await server.routeSetClient().resolveRouteSet(RouteSetName("RS-LAB"))
            }
        }
    }

    @Test("The session enforces the byte ceiling before interpreting selectors")
    func frameLimit() async throws {
        let payload = "192.0.2.0/24 2001:db8::/48"
        try await withServer(.membershipPayload(payload)) { server in
            let config = IRRdSessionConfiguration(host: "127.0.0.1", port: server.port, maximumResponseBytes: 16)
            await #expect(throws: IRRdSessionError.responseTooLarge(limit: 16, announced: payload.utf8.count + 1)) {
                try await IRRdRouteSetClient(configuration: config).resolveRouteSet(RouteSetName("RS-LAB"))
            }
        }
    }

    @Test("Invalid client limits fail before sending commands")
    func invalidLimits() async throws {
        try await withServer(.membershipPayload("")) { server in
            for client in [
                server.routeSetClient(maximumMemberTokens: -1), server.routeSetClient(operationTimeout: .zero),
            ] {
                do {
                    _ = try await client.resolveRouteSet(RouteSetName("RS-LAB"))
                    Issue.record("Expected invalid configuration")
                } catch IRRdSessionError.invalidConfiguration {
                    // Expected; the diagnostic text is not part of the contract.
                }
            }
            #expect(server.commands.snapshot().isEmpty)
        }
    }

    @Test("An operation deadline interrupts the longer response timeout")
    func operationDeadline() async throws {
        try await withServer(.stalledRoute) { server in
            await #expect(throws: IRRdRouteSetClientError.operationTimedOut) {
                try await server.routeSetClient(operationTimeout: .seconds(1)).resolveRouteSet(RouteSetName("RS-LAB"))
            }
            #expect(await server.routeReceived.wait(timeout: .seconds(2)))
            #expect(await server.connectionClosed.wait(timeout: .seconds(2)))
        }
    }

    @Test("Cancelling an in-flight recursive query closes the connection")
    func cancellation() async throws {
        try await withServer(.stalledRoute) { server in
            let query = Task { try await server.routeSetClient().resolveRouteSet(RouteSetName("RS-LAB")) }
            defer { query.cancel() }
            try #require(await server.routeReceived.wait(timeout: .seconds(2)))
            query.cancel()
            await #expect(throws: CancellationError.self) { try await query.value }
            #expect(await server.connectionClosed.wait(timeout: .seconds(2)))
        }
    }
}

extension FakeIRRdServer {
    fileprivate func routeSetClient(
        maximumMemberTokens: Int = 100_000, operationTimeout: Duration = .seconds(60)
    ) -> IRRdRouteSetClient {
        IRRdRouteSetClient(
            configuration: .init(host: "127.0.0.1", port: port, queryTimeout: .seconds(5)),
            maximumMemberTokens: maximumMemberTokens,
            operationTimeout: operationTimeout)
    }
}
