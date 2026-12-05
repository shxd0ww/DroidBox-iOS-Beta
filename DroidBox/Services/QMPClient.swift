import Foundation
import Network

/// Tiny QMP client over loopback TCP. Used for graceful shutdown, snapshot-save/load/delete and querying jobs.
final class QMPClient {
    private let conn: NWConnection
    private let q = DispatchQueue(label: "droidbox.qmp")
    private var buffer = Data()
    private var waiters: [(Data) -> Bool] = []     // return true when consumed
    private(set) var ready = false

    init(port: UInt16) {
        conn = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
    }

    func connect(timeout: TimeInterval = 10, completion: @escaping (Bool) -> Void) {
        var done = false
        conn.stateUpdateHandler = { [weak self] st in
            guard let self = self else { return }
            switch st {
            case .ready: self.receiveLoop(); self.onGreeting { ok in if !done { done = true; completion(ok) } }
            case .failed, .cancelled: if !done { done = true; completion(false) }
            default: break
            }
        }
        conn.start(queue: q)
        q.asyncAfter(deadline: .now() + timeout) { if !done { done = true; completion(false) } }
    }

    private func onGreeting(_ cb: @escaping (Bool) -> Void) {
        q.async {
            self.waiters.append { line in
                guard let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any], o["QMP"] != nil else { return false }
                self.send(["execute": "qmp_capabilities"]) { _ in self.ready = true; cb(true) }
                return true
            }
            self.drain()
        }
    }

    private func receiveLoop() {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isDone, err in
            guard let self = self else { return }
            if let d = data { self.q.async { self.buffer.append(d); self.drain() } }
            if err == nil && !isDone { self.receiveLoop() }
        }
    }

    private func drain() {
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = buffer.subdata(in: buffer.startIndex..<nl)
            buffer.removeSubrange(buffer.startIndex...nl)
            guard !line.isEmpty else { continue }
            if let i = waiters.firstIndex(where: { $0(line) }) { waiters.remove(at: i) }   // events with no waiter are dropped
        }
    }

    /// Sends a command and calls back with the `return` object (or an error string).
    func send(_ cmd: [String: Any], completion: @escaping (Result<Any?, NSError>) -> Void) {
        q.async {
            let id = UUID().uuidString
            var c = cmd; c["id"] = id
            guard let data = try? JSONSerialization.data(withJSONObject: c) else { return }
            self.waiters.append { line in
                guard let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any], (o["id"] as? String) == id else { return false }
                if let e = o["error"] as? [String: Any] {
                    completion(.failure(NSError(domain: "QMP", code: 1, userInfo: [NSLocalizedDescriptionKey: (e["desc"] as? String) ?? "QMP error"])))
                } else { completion(.success(o["return"])) }
                return true
            }
            self.conn.send(content: data + Data([0x0A]), completion: .contentProcessed { _ in })
        }
    }

    func close() { conn.cancel() }

    // MARK: snapshots (QEMU ≥ 6.0 job-based commands). `nodes` are the overlay node names; vmstate goes to the first.
    func saveSnapshot(tag: String, nodes: [String], completion: @escaping (Result<Void, NSError>) -> Void) {
        runJob(["execute": "snapshot-save", "arguments": ["job-id": "save-\(tag)", "tag": tag, "vmstate": nodes[0], "devices": nodes]], jobID: "save-\(tag)", completion: completion)
    }
    func loadSnapshot(tag: String, nodes: [String], completion: @escaping (Result<Void, NSError>) -> Void) {
        runJob(["execute": "snapshot-load", "arguments": ["job-id": "load-\(tag)", "tag": tag, "vmstate": nodes[0], "devices": nodes]], jobID: "load-\(tag)", completion: completion)
    }
    func deleteSnapshot(tag: String, nodes: [String], completion: @escaping (Result<Void, NSError>) -> Void) {
        runJob(["execute": "snapshot-delete", "arguments": ["job-id": "del-\(tag)", "tag": tag, "devices": nodes]], jobID: "del-\(tag)", completion: completion)
    }

    private func runJob(_ cmd: [String: Any], jobID: String, completion: @escaping (Result<Void, NSError>) -> Void) {
        send(cmd) { [weak self] r in
            if case .failure(let e) = r { completion(.failure(e)); return }
            self?.pollJob(jobID, completion: completion)
        }
    }

    /// Polls `query-jobs` until the job concludes, then dismisses it. Reports the job's real error, if any.
    private func pollJob(_ id: String, completion: @escaping (Result<Void, NSError>) -> Void) {
        send(["execute": "query-jobs"]) { [weak self] r in
            guard let self = self else { return }
            guard case .success(let v) = r, let jobs = v as? [[String: Any]] else { completion(.failure(NSError(domain: "QMP", code: 2))); return }
            guard let job = jobs.first(where: { ($0["id"] as? String) == id }) else { completion(.success(())); return }
            let status = job["status"] as? String ?? ""
            if status == "concluded" {
                let err = job["error"] as? String
                self.send(["execute": "job-dismiss", "arguments": ["id": id]]) { _ in
                    if let err = err { completion(.failure(NSError(domain: "QMP", code: 3, userInfo: [NSLocalizedDescriptionKey: err]))) }
                    else { completion(.success(())) }
                }
            } else { self.q.asyncAfter(deadline: .now() + 0.5) { self.pollJob(id, completion: completion) } }
        }
    }
}
