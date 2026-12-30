import Cocoa

/// Talks to monitors off the main thread. While a slider moves, only the newest value is sent.
final class MonitorControl {
    private let queue = DispatchQueue(label: "deskglow.monitor")
    private let lock = NSLock()
    private var pending: [String: UInt16] = [:]
    private var links: [CGDirectDisplayID: DGMonitorLink] = [:] // used on `queue` only

    func reset() { queue.async { self.links = [:] } }

    private func link(_ id: CGDirectDisplayID, _ only: Bool) -> DGMonitorLink? {
        if let l = links[id] { return l }
        let l = DGMonitorLink.find(display: id, onlyExternal: only)
        links[id] = l
        return l
    }

    func write(_ id: CGDirectDisplayID, only: Bool, code: VCP, value: UInt16, done: ((Bool) -> Void)? = nil) {
        let key = "\(id)-\(code.rawValue)"
        lock.lock(); pending[key] = value; lock.unlock()
        queue.async {
            self.lock.lock(); let newest = self.pending.removeValue(forKey: key); self.lock.unlock()
            guard let newest = newest else { return } // a newer value was already sent
            let address = code == .lgInput ? DDCPacket.lgInputAddress : DDCPacket.standardAddress
            let packet = Data(DDCPacket.write(code: code.rawValue, value: newest, address: address))
            let ok = self.link(id, only)?.send(packet, address: address) ?? false
            if !ok { self.links[id] = nil }
            if let done = done { DispatchQueue.main.async { done(ok) } }
        }
    }

    func read(_ id: CGDirectDisplayID, only: Bool, codes: [VCP], done: @escaping ([VCP: DDCReply]) -> Void) {
        queue.async {
            var result: [VCP: DDCReply] = [:]
            for code in codes {
                var reply = DDCReply.invalid
                for _ in 0..<4 where reply == .invalid {
                    let request = Data(DDCPacket.readRequest(code: code.rawValue))
                    if let data = self.link(id, only)?.query(request, address: DDCPacket.standardAddress) {
                        reply = DDCPacket.parse([UInt8](data), code: code.rawValue)
                    }
                }
                result[code] = reply
            }
            DispatchQueue.main.async { done(result) }
        }
    }
}
