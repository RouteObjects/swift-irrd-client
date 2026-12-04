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

/// The visible terminal ASNs of one server-recursive AS-set query.
public struct ASSetResolution: Sendable, Equatable {
    /// The normalized root name submitted to the server.
    public let name: ASSetName
    /// Distinct members in numeric order. An empty answer does not prove the root is absent.
    public let members: [AutonomousSystemNumber]
    /// The configured endpoint hostname, after trimming surrounding whitespace.
    public let host: String
    /// The configured endpoint port.
    public let port: Int
    /// The ordered sources acknowledged for this session, not per-member provenance.
    public let selectedSources: [String]
}

/// Domain errors specific to AS-set names, membership payloads and resolution budgets.
public enum IRRdASSetClientError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The operand is outside the client's strict AS-set name profile.
    case invalidName
    /// A token is not a canonical AS-prefixed asplain number. Positions are one-based.
    case invalidMember(position: Int)
    /// The received token count, before deduplication, exceeded the configured ceiling.
    case memberLimitExceeded(limit: Int)
    /// The entire lookup, including parsing and sorting, exceeded its time budget.
    case operationTimedOut

    public var description: String {
        switch self {
        case .invalidName: "Invalid AS-set name"
        case .invalidMember(let position): "Invalid AS-set member at token \(position)"
        case .memberLimitExceeded(let limit): "AS-set response exceeded the \(limit)-token limit"
        case .operationTimedOut: "AS-set resolution timed out"
        }
    }
}

/// A typed client for recursive AS-set membership on a compact-WHOIS IRRd endpoint.
public struct IRRdASSetClient: Sendable {
    /// The endpoint, source selection, response deadlines and byte ceilings.
    public let configuration: IRRdSessionConfiguration
    /// Maximum number of received ASN tokens, counting repeated occurrences.
    public let maximumMemberTokens: Int
    /// Monotonic time budget for the complete operation, in addition to session deadlines.
    public let operationTimeout: Duration

    /// Creates a client. Limits are checked before opening a connection.
    /// A zero token limit accepts only empty answers. Timeouts must fit positive Int64 nanoseconds.
    public init(
        configuration: IRRdSessionConfiguration = .init(),
        maximumMemberTokens: Int = 100_000,
        operationTimeout: Duration = .seconds(60)
    ) {
        self.configuration = configuration
        self.maximumMemberTokens = maximumMemberTokens
        self.operationTimeout = operationTimeout
    }

    /// Asks the server to recursively expand one AS-set and validates the complete answer.
    ///
    /// A successful empty payload, an empty success, and “not found” all mean no visible
    /// members. The compact answer cannot establish completeness or membership paths.
    /// No origin-prefix queries are performed and no partial answer is returned.
    /// - Throws: ``IRRdASSetClientError``, ``IRRdSessionError``, or `CancellationError`.
    public func resolveASSet(_ name: ASSetName) async throws -> ASSetResolution {
        try Task.checkCancellation()
        guard maximumMemberTokens >= 0 else {
            throw IRRdSessionError.invalidConfiguration("maximum member tokens must not be negative")
        }
        guard operationTimeout.nioTimeAmount != nil else {
            throw IRRdSessionError.invalidConfiguration("operation timeout must fit positive Int64 nanoseconds")
        }
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: operationTimeout)
        @Sendable func checkProgress() throws {
            try Task.checkCancellation()
            guard clock.now < deadline else { throw IRRdASSetClientError.operationTimedOut }
        }

        // CHANGE: A per-response timeout restarts at each handshake reply and cannot bound
        // CPU work. Race one monotonic deadline against the whole session, then join both
        // children so a timed-out or cancelled lookup never leaves a socket task behind.
        do {
            let result = try await withThrowingTaskGroup(of: ASSetResolution.self) { group in
                group.addTask {
                    try await query(name, checkProgress: checkProgress)
                }
                group.addTask {
                    try await clock.sleep(until: deadline)
                    throw IRRdASSetClientError.operationTimedOut
                }
                defer { group.cancelAll() }
                guard let result = try await group.next() else { throw CancellationError() }
                return result
            }
            try checkProgress()
            return result
        } catch {
            // A closing channel can also report EOF when a parent cancels the lookup.
            try Task.checkCancellation()
            throw error
        }
    }

    private func query(_ name: ASSetName, checkProgress: @Sendable () throws -> Void) async throws -> ASSetResolution {
        try checkProgress()
        let session = IRRdSessionClient(configuration: configuration, clientID: "irrresolve")
        let batch = try await session.execute([.recursiveMembers(name.key)]) {
            _, response -> [AutonomousSystemNumber] in
            switch response {
            case .success(let payload, _):
                try ASSetMembers.parse(payload, maximumMemberTokens: maximumMemberTokens, checkProgress: checkProgress)
            case .empty, .notFound: []
            }
        }
        guard let members = batch.values.first else {
            throw IRRdSessionError.protocolViolation("missing AS-set query response")
        }
        return ASSetResolution(
            name: name,
            members: members,
            host: configuration.host.trimmingCharacters(in: .whitespacesAndNewlines),
            port: configuration.port,
            selectedSources: batch.selectedSources
        )
    }
}
