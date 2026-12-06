//===----------------------------------------------------------------------===//
//
// This source file is part of the prefixlist project.
//
// Copyright (c) 2026 Craig A. Munro
//
// Licensed under the Apache License, Version 2.0.
// See the LICENSE file for details.
//
// SPDX-License-Identifier: Apache-2.0
//
//===----------------------------------------------------------------------===//

import NIOCore
import NIOPosix

/// One ephemeral loopback listener per test case; no global endpoint or shared session state.
func withASLabPeer(_ snapshot: ASLabSnapshot, _ body: (Int) async throws -> Void) async throws {
    enum PeerError: Error { case missingPort }
    let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
    do {
        let listener = try await ServerBootstrap(group: group)
            .childChannelInitializer { channel in
                channel.eventLoop.makeCompletedFuture {
                    try channel.pipeline.syncOperations.addHandler(PeerHandler(snapshot))
                }
            }
            .bind(host: "127.0.0.1", port: 0).get()
        do {
            guard let port = listener.localAddress?.port else { throw PeerError.missingPort }
            try await body(port)
        } catch {
            try? await listener.close().get()
            throw error
        }
        try await listener.close().get()
    } catch {
        try? await group.shutdownGracefully()
        throw error
    }
    try await group.shutdownGracefully()
}

private final class PeerHandler: ChannelInboundHandler {
    typealias InboundIn = ByteBuffer
    typealias OutboundOut = ByteBuffer

    private enum Phase { case start, identify, discover, select, ready, finished }
    private let snapshot: ASLabSnapshot
    private var phase = Phase.start
    private var line: [UInt8] = []

    init(_ snapshot: ASLabSnapshot) { self.snapshot = snapshot }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        for byte in unwrapInboundIn(data).readableBytesView {
            if phase == .finished { return }
            if byte == 10 {
                let command = String(decoding: line, as: UTF8.self)
                line.removeAll(keepingCapacity: true)
                handle(command, context: context)
            } else if byte < 128, line.count < 128 {
                line.append(byte)
            } else {
                reject(context)
            }
        }
    }

    private func handle(_ command: String, context: ChannelHandlerContext) {
        let reply: String
        switch (phase, command) {
        case (.start, "!!"):
            phase = .identify
            return  // IRRd's multi-command marker has no acknowledgement.
        case (.identify, "!n irrresolve"), (.identify, "!n asroutes"):
            phase = .discover
            reply = "C\n"
        case (.discover, "!s-lc"):
            phase = .select
            reply = frame("ALT,LABA")
        case (.select, "!sLABA"):
            // CHANGE: Requiring explicit selection on *each* session catches a consumer
            // that forwards the ASNs but forgets the registry view for origin lookups.
            phase = .ready
            reply = "C\n"
        case (.ready, "!q"):
            phase = .finished
            context.close(promise: nil)
            return
        case (.ready, let query):
            guard let payload = snapshot.payload(for: query) else { return reject(context) }
            reply = frame(payload)
        default:
            return reject(context)
        }
        context.writeAndFlush(wrapOutboundOut(ByteBuffer(string: reply)), promise: nil)
    }

    private func frame(_ text: String) -> String {
        "A\(text.utf8.count + 1)\n\(text)\nC\n"
    }

    private func reject(_ context: ChannelHandlerContext) {
        phase = .finished
        let channel = context.channel
        context.writeAndFlush(wrapOutboundOut(ByteBuffer(string: "F unexpected fixture command\n")))
            .whenComplete { _ in channel.close(promise: nil) }
    }
}
