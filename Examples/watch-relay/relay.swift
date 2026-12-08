// Minimal 一起看 relay: a WebSocket server that forwards each text message to the other connections of the same room.
// A connection joins the room named by the `room` field of its first message (Aroha also adds `?room=CODE` to the URL
// for relays that group by URL). No dependencies: `swift relay.swift [port]` on any Mac (default 8765); put it behind
// a TLS proxy (Caddy, nginx) for wss:// on the internet.
import Foundation
import Network

let port = NWEndpoint.Port(rawValue: UInt16(CommandLine.arguments.dropFirst().first ?? "") ?? 8765)!
let queue = DispatchQueue(label: "relay")

final class Relay: @unchecked Sendable {
    var rooms: [String: [ObjectIdentifier: NWConnection]] = [:]
    var roomOf: [ObjectIdentifier: String] = [:]

    func accept(_ c: NWConnection) {
        let id = ObjectIdentifier(c)
        c.stateUpdateHandler = { [self] state in
            switch state {
            case .failed, .cancelled:
                if let code = roomOf.removeValue(forKey: id) {
                    rooms[code]?[id] = nil
                    if rooms[code]?.isEmpty == true { rooms[code] = nil }
                    print("left \(code): \(rooms[code]?.count ?? 0) left")
                }
            default: break
            }
        }
        c.start(queue: queue)
        receive(c)
    }

    private func receive(_ c: NWConnection) {
        c.receiveMessage { [self] data, context, _, error in
            if error != nil { c.cancel(); return }
            let id = ObjectIdentifier(c)
            if let data, let meta = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata {
                if meta.opcode == .close { c.cancel(); return }
                if meta.opcode == .text {
                    if roomOf[id] == nil,
                       let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let code = j["room"] as? String, !code.isEmpty {
                        roomOf[id] = code
                        rooms[code, default: [:]][id] = c
                        print("joined \(code): \(rooms[code]!.count) in room")
                    }
                    if let code = roomOf[id] {
                        for (other, peer) in rooms[code] ?? [:] where other != id {
                            let ctx = NWConnection.ContentContext(identifier: "text", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
                            peer.send(content: data, contentContext: ctx, isComplete: true, completion: .contentProcessed { _ in })
                        }
                    }
                }
            }
            receive(c)
        }
    }
}

let ws = NWProtocolWebSocket.Options()
ws.autoReplyPing = true
let params = NWParameters.tcp
params.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)
let listener = try NWListener(using: params, on: port)
let relay = Relay()
listener.newConnectionHandler = { relay.accept($0) }
listener.start(queue: queue)
print("一起看 relay on ws://0.0.0.0:\(port)")
dispatchMain()
