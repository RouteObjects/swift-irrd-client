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

@Suite("IRRd AS-set membership loopback integration")
struct ASSetMembershipIntegrationTests {
    @Test("AS-LAB uses one recursive query and matches the frozen membership oracle")
    func recursiveASLabMembership() async throws {
        let oracle = try LabFixture.asLab.expected("asns.txt")
        // CHANGE: Script the wire reply independently; reading it from the oracle would hide ordering and duplicate bugs.
        try await withServer(.membershipPayload("AS64497 AS64496 AS64497")) { server in
            let name = try ASSetName("as-lab")
            let result: ASSetResolution = try await server.membershipClient(sources: ["laba"]).resolveASSet(name)
            let members: [AutonomousSystemNumber] = result.members
            #expect(Data(members.map { "AS\($0.rawValue)\n" }.joined().utf8) == oracle)
            #expect(result.name.value == "AS-LAB")
            #expect(result.host == "127.0.0.1")
            #expect(result.port == server.port)
            #expect(result.selectedSources == ["LABA"])
            #expect(await server.connectionClosed.wait(timeout: .seconds(2)))
            #expect(server.commands.snapshot() == ["!!", "!n irrresolve", "!s-lc", "!sLABA", "!iAS-LAB,1", "!q"])
        }
    }

    @Test("empty and not-found replies retain the discovered ordered sources", arguments: ["C", "D"])
    func noVisibleMembers(status: String) async throws {
        try await withServer(.membershipStatus(status)) { server in
            let result = try await server.membershipClient().resolveASSet(ASSetName("AS-LAB"))
            #expect(result.members.isEmpty)
            #expect(result.selectedSources == ["DEFAULT", "ALT"])
            #expect(await server.connectionClosed.wait(timeout: .seconds(2)))
            #expect(
                server.commands.snapshot() == ["!!", "!n irrresolve", "!s-lc", "!sDEFAULT,ALT", "!iAS-LAB,1", "!q"])
        }
    }

    @Test("a malformed member fails the whole lookup at its one-based position")
    func malformedMember() async throws {
        try await withServer(.membershipPayload("AS64496 AS-LAB-CHILD AS64497")) { server in
            await #expect(throws: IRRdASSetClientError.invalidMember(position: 2)) {
                try await server.membershipClient().resolveASSet(ASSetName("AS-LAB"))
            }
            #expect(await server.connectionClosed.wait(timeout: .seconds(2)))
        }
    }

    @Test("a repeated ASN consumes the wire token limit before deduplication")
    func duplicateStillCounts() async throws {
        try await withServer(.membershipPayload("AS64496 AS64496")) { server in
            await #expect(throws: IRRdASSetClientError.memberLimitExceeded(limit: 1)) {
                try await server.membershipClient(maximumMemberTokens: 1).resolveASSet(ASSetName("AS-LAB"))
            }
            #expect(await server.connectionClosed.wait(timeout: .seconds(2)))
        }
    }

    @Test("a zero token budget permits only empty membership")
    func emptyOnlyBudget() async throws {
        try await withServer(.membershipPayload("")) { server in
            let result = try await server.membershipClient(maximumMemberTokens: 0).resolveASSet(ASSetName("AS-LAB"))
            #expect(result.members.isEmpty)
        }
        try await withServer(.membershipPayload("AS64496")) { server in
            await #expect(throws: IRRdASSetClientError.memberLimitExceeded(limit: 0)) {
                try await server.membershipClient(maximumMemberTokens: 0).resolveASSet(ASSetName("AS-LAB"))
            }
        }
    }

    @Test("server rejection retains its transport error rather than returning an empty expansion")
    func rejection() async throws {
        try await withServer(.membershipStatus("F fixture rejected request")) { server in
            await #expect(throws: IRRdSessionError.serverFailure("fixture rejected request")) {
                try await server.membershipClient().resolveASSet(ASSetName("AS-LAB"))
            }
            #expect(await server.connectionClosed.wait(timeout: .seconds(2)))
        }
    }

    @Test("the session's frame ceiling still applies before member parsing")
    func frameLimit() async throws {
        let payload = "AS64497 AS64496 AS64497"
        try await withServer(.membershipPayload(payload)) { server in
            let client = IRRdASSetClient(
                configuration: .init(host: "127.0.0.1", port: server.port, maximumResponseBytes: 16))
            await #expect(throws: IRRdSessionError.responseTooLarge(limit: 16, announced: payload.utf8.count + 1)) {
                try await client.resolveASSet(ASSetName("AS-LAB"))
            }
            #expect(await server.connectionClosed.wait(timeout: .seconds(2)))
        }
    }

    @Test("an in-flight cancellation closes the connection and preserves CancellationError")
    func cancellation() async throws {
        try await withServer(.stalledRoute) { server in
            let query = Task { try await server.membershipClient().resolveASSet(ASSetName("AS-LAB")) }
            defer { query.cancel() }
            try #require(await server.routeReceived.wait(timeout: .seconds(2)))
            query.cancel()
            await #expect(throws: CancellationError.self) { try await query.value }
            #expect(await server.connectionClosed.wait(timeout: .seconds(2)))
        }
    }

    @Test("the whole-operation deadline expires before a longer per-response timeout")
    func operationDeadline() async throws {
        try await withServer(.stalledRoute) { server in
            await #expect(throws: IRRdASSetClientError.operationTimedOut) {
                try await server.membershipClient(operationTimeout: .seconds(1)).resolveASSet(ASSetName("AS-LAB"))
            }
            #expect(await server.routeReceived.wait(timeout: .seconds(2)))
            #expect(await server.connectionClosed.wait(timeout: .seconds(2)))
        }
    }

    @Test("invalid member limits and operation deadlines are rejected without writing commands")
    func rejectsInvalidLimits() async throws {
        try await withServer(.stalledRoute) { server in
            let name = try ASSetName("AS-LAB")
            for client in [
                server.membershipClient(maximumMemberTokens: -1),
                server.membershipClient(operationTimeout: .zero),
                server.membershipClient(operationTimeout: .seconds(Int64.max)),
            ] {
                do {
                    _ = try await client.resolveASSet(name)
                    Issue.record("Expected invalid configuration")
                } catch IRRdSessionError.invalidConfiguration {
                    // Expected; the diagnostic message is not a wire contract.
                }
            }
            #expect(server.commands.snapshot().isEmpty)
        }
    }
}

extension FakeIRRdServer {
    fileprivate func membershipClient(
        sources: [String]? = nil,
        maximumMemberTokens: Int = 100_000,
        operationTimeout: Duration = .seconds(60)
    ) -> IRRdASSetClient {
        IRRdASSetClient(
            configuration: .init(host: "127.0.0.1", port: port, sources: sources, queryTimeout: .seconds(5)),
            maximumMemberTokens: maximumMemberTokens,
            operationTimeout: operationTimeout
        )
    }
}
