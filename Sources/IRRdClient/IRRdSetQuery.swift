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

// CHANGE: Both typed set lookups have one recursive query and one time budget.
// Keep the wire session and cancellation race independent of the terminal member type.
struct IRRdSetQuery: Sendable {
    let configuration: IRRdSessionConfiguration
    let maximumMemberTokens: Int
    let operationTimeout: Duration

    func execute<Members: Sendable>(
        _ key: IRRdSetKey,
        timeoutError: any Error,
        parse: @escaping @Sendable (String, Int, () throws -> Void) throws -> Members
    ) async throws -> (members: Members, selectedSources: [String]) {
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
            guard clock.now < deadline else { throw timeoutError }
        }

        // Per-response timeouts restart during the handshake and cannot bound CPU work.
        // Join both children so a cancelled or timed-out session leaves no socket task behind.
        do {
            let batch = try await withThrowingTaskGroup(of: IRRdBatchResult<Members>.self) { group in
                group.addTask {
                    try checkProgress()
                    let session = IRRdSessionClient(configuration: configuration, clientID: "irrresolve")
                    return try await session.execute([.recursiveMembers(key)]) { _, response in
                        let payload: String
                        switch response {
                        case .success(let text, _): payload = text
                        case .empty, .notFound: payload = ""
                        }
                        return try parse(payload, maximumMemberTokens, checkProgress)
                    }
                }
                group.addTask {
                    try await clock.sleep(until: deadline)
                    throw timeoutError
                }
                defer { group.cancelAll() }
                guard let result = try await group.next() else { throw CancellationError() }
                return result
            }
            try checkProgress()
            guard let members = batch.values.first else {
                throw IRRdSessionError.protocolViolation("missing recursive set query response")
            }
            return (members, batch.selectedSources)
        } catch {
            // A closing channel can also report EOF when a parent cancels the lookup.
            try Task.checkCancellation()
            throw error
        }
    }
}
