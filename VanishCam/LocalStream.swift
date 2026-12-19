import Foundation
import Network
import CoreImage
import Metal
import Darwin

// Optional, single-viewer MJPEG output for an OBS browser source on trusted Wi-Fi.
final class LocalStream {
    private let queue = DispatchQueue(label:"local.wifi.output",qos:.utility)
    private let free = DispatchSemaphore(value:1)
    private let context = CIContext(options:[.cacheIntermediates:false])
    private var listener: NWListener?
    private var client: NWConnection?
    private var path = ""
    private let lock = NSLock()
    private var connected = false
    private func ready(_ flag: Bool) { lock.lock(); connected = flag; lock.unlock() }

    func reserveFrame() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return connected && free.wait(timeout:.now()) == .success
    }
    func dropFrame() { free.signal() }
    private func address() -> String? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let head else { return nil }
        defer { freeifaddrs(head) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = head
        while let node = cursor {
            let item = node.pointee
            cursor = item.ifa_next
            guard String(cString:item.ifa_name) == "en0", let address = item.ifa_addr,
                  Int32(address.pointee.sa_family) == AF_INET else { continue }
            var buf = [CChar](repeating:0,count:Int(NI_MAXHOST))
            if getnameinfo(address,socklen_t(address.pointee.sa_len),&buf,socklen_t(buf.count),nil,0,NI_NUMERICHOST) == 0 {
                return String(cString:buf)
            }
        }
        return nil
    }
    func start(_ update: @escaping (String) -> Void) {
        queue.async { [self] in
            stopInternal()
            guard let ip = address() else { update("Подключитесь к Wi-Fi"); return }
            do {
                let parameters = NWParameters.tcp
                parameters.requiredInterfaceType = .wifi
                let server = try NWListener(using: parameters,on:.any)
                listener = server
                path = "/" + UUID().uuidString.lowercased()
                server.stateUpdateHandler = { [weak self,weak server] state in
                    guard let self, let server, self.listener === server else { return }
                    switch state {
                    case .ready:
                        if let port = server.port { update("http://\(ip):\(port.rawValue)\(self.path)") }
                    case .failed(let err): update(err.localizedDescription); self.stopInternal()
                    case .waiting: update("Проверьте доступ к локальной сети")
                    default: break
                    }
                }
                server.newConnectionHandler = { [weak self,weak server] c in
                    guard let self, let server, self.listener === server else { c.cancel(); return }
                    c.start(queue:self.queue)
                    self.request(c,Data())
                    self.queue.asyncAfter(deadline:.now()+5) { [weak self, weak c] in
                        if let c, self?.client !== c { c.cancel() }
                    }
                }
                server.start(queue:queue)
            } catch { update(error.localizedDescription) }
        }
    }

    private func request(_ c: NWConnection,_ prior: Data) {
        c.receive(minimumIncompleteLength:1,maximumLength:4096) { [weak self] data,_,done,error in
            guard let self, self.listener != nil, let data, error == nil, !done else { c.cancel(); return }
            let bytes = prior + data
            guard bytes.count <= 8192 else { c.cancel(); return }
            let text = String(decoding: bytes,as:UTF8.self)
            guard text.contains("\r\n\r\n") else { self.request(c,bytes); return }
            if text.hasPrefix("GET \(self.path) HTTP/") {
                let body = "<body style='margin:0;background:#000'><img style='width:100%;height:100%;object-fit:contain' src='\(self.path)/video'></body>"
                let head = "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\nContent-Length: \(body.utf8.count)\r\n\r\n"
                c.send(content:Data((head+body).utf8),completion:.contentProcessed { _ in c.cancel() })
                return
            }
            guard text.hasPrefix("GET \(self.path)/video HTTP/") else { c.cancel(); return }
            self.client?.cancel(); self.client = c
            let head = "HTTP/1.1 200 OK\r\nContent-Type: multipart/x-mixed-replace; boundary=frame\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
            c.send(content:Data(head.utf8),completion:.contentProcessed { [weak self] error in
                guard let self, self.client === c else { return }
                self.ready(error == nil)
            })
        }
    }

    func encode(_ texture: MTLTexture) {
        queue.async { [self] in
            let rgb = CGColorSpaceCreateDeviceRGB()
            guard let c = client, let input = CIImage(mtlTexture:texture,options:[.colorSpace:rgb]) else { dropFrame(); return }
            let factor = min(1,1280 / max(input.extent.width,input.extent.height))
            let image = input.oriented(.downMirrored).transformed(by:CGAffineTransform(scaleX:factor,y:factor))
            guard let jpg = context.jpegRepresentation(of:image,colorSpace:rgb,options:[:]) else { dropFrame(); return }
            var data = Data("--frame\r\nContent-Type: image/jpeg\r\nContent-Length: \(jpg.count)\r\n\r\n".utf8)
            data.append(jpg); data.append(Data("\r\n".utf8))
            c.send(content:data,completion:.contentProcessed { [weak self] error in
                guard let self else { return }
                if error != nil && self.client === c { self.ready(false); self.client = nil; c.cancel() }
                self.dropFrame()
            })
        }
    }
    func stop() { queue.async { [self] in stopInternal() } }
    private func stopInternal() {
        ready(false); path = ""
        client?.cancel(); client = nil
        listener?.cancel(); listener = nil
    }
}
