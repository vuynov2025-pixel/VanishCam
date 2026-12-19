import Foundation
import AVFoundation
import Combine
import Metal
import QuartzCore
import UIKit

struct Options: Equatable {
    var mode: Effect = .crows
    var hold = 1.0
    var quality = 1
    var flashes = false
    var liveRoom = false
    var audio = true
    var mirror = true
    var rate = 60
    var lens = 0
    var gestures = true
}

struct Status {
    var phase: Phase = .live
    var size = "Открываю камеру…"
    var seconds = 0
    var hands = 0
    var held = 0.0
    var progress = 0.0
    var warning = ""
}

final class Camera: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    @Published private(set) var status = Status()
    @Published private(set) var fault = ""
    @Published private(set) var link = ""
    @Published private(set) var sharing = false
    @Published var options = Options() {
        didSet {
            let state = options
            queue.async { self.apply(state) }
        }
    }

    let device = MTLCreateSystemDefaultDevice()
    let lenses: [AVCaptureDevice] = {
        let discovery = AVCaptureDevice.DiscoverySession(deviceTypes:[.builtInWideAngleCamera,.builtInUltraWideCamera,.builtInTelephotoCamera],mediaType:.video,position:.unspecified)
        return discovery.devices.sorted { ($0.position == .front ? 0 : 1) < ($1.position == .front ? 0 : 1) }
    }()
    private let queue = DispatchQueue(label:"camera.frames",qos:.userInitiated)
    private let recognition = DispatchQueue(label:"camera.vision",qos:.userInitiated)
    private let tracker = Tracker()
    private let eyes = EyeLocator()
    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private weak var layer: CAMetalLayer?
    private var renderer: Renderer?
    private var orientation = AVCaptureVideoOrientation.portrait
    private var current = Options()
    private var clock = Timeline()
    private var reading = Reading()
    private var frozen: Reading?
    private var player: AVAudioPlayer?
    private var running = false, analyzing = false, online = false
    private var generation = 0, frames = 0
    private var lastAnalysis = 0.0, lastUI = 0.0, lastFPS = 0.0
    private var dimensions = ""
    private var warning = ""
    private var shareRevision = 0
    private var active = true

    private func show(_ error: String) {
        DispatchQueue.main.async { self.fault = error }
    }
    func attach(_ surface: CAMetalLayer) {
        queue.async { self.layer = surface }
        resume()
    }
    func resume() {
        active = true
        switch AVCaptureDevice.authorizationStatus(for:.video) {
        case .authorized: start()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for:.video) { granted in
                DispatchQueue.main.async {
                    if granted && self.active { self.start() }
                    if !granted { self.show("Разрешите доступ к камере в настройках iPhone.") }
                }
            }
        default: show("Разрешите доступ к камере в настройках iPhone.")
        }
    }
    func suspend() {
        active = false; setStream(false)
        queue.async {
            self.running = false; self.session.stopRunning()
            self.reset()
        }
    }
    private func start() {
        queue.async {
            guard self.layer != nil, !self.running else { return }
            self.running = true
            self.configure()
        }
    }
    private func reset() {
        generation += 1
        clock.clear(); reading = Reading(); frozen = nil
        renderer?.reset(); player?.stop()
        lastFPS = CACurrentMediaTime(); frames = 0; dimensions = ""; warning = ""
    }
    private var choosing = false
    func pauseGestures(_ paused: Bool) {
        queue.async {
            self.choosing = paused
            self.generation += 1
            self.clock.requireRelease()
        }
    }
    func choose(_ mode: Effect) {
        var next = options
        next.mode = mode
        if mode == .teleport { next.gestures = true }
        options = next
    }
    private func apply(_ value: Options) {
        let old = current; current = value
        if value.mode != clock.mode {
            generation += 1; frozen = nil; player?.stop(); renderer?.resetEffect()
            clock.select(value.mode)
        }
        clock.hold = max(0.1,value.hold)
        if !value.audio { player?.stop() }
        if running && (value.lens != old.lens || value.rate != old.rate || value.mirror != old.mirror) { configure() }
    }
    func orient(_ new: AVCaptureVideoOrientation) {
        queue.async {
            guard self.orientation != new else { return }
            self.orientation = new
            if self.running { self.configure() }
        }
    }
    private func configure() {
        session.stopRunning(); reset()
        guard let device, lenses.indices.contains(current.lens) else {
            show("Нужен iPhone с камерой и поддержкой Metal."); running = false; return
        }
        do {
            if renderer == nil { renderer = try Renderer(device) }
            let camera = lenses[current.lens]
            let input = try AVCaptureDeviceInput(device:camera)
            session.beginConfiguration()
            do {
                defer { session.commitConfiguration() }
                session.inputs.forEach { session.removeInput($0) }
                session.outputs.forEach { session.removeOutput($0) }
                guard session.canAddInput(input) else { throw RenderFailure("Не удалось выбрать камеру") }
                session.addInput(input)
                if session.canSetSessionPreset(.inputPriority) { session.sessionPreset = .inputPriority }
                let formats = camera.formats.filter { fmt in
                    let size = CMVideoFormatDescriptionGetDimensions(fmt.formatDescription)
                    return size.width <= 1920 && size.width >= 640 && size.width*9 == size.height*16
                }
                let rates = current.rate == 60 ? [60,30,24] : [30,24]
                for rate in rates {
                    let allowed = formats.filter { fmt in
                        fmt.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= Double(rate) && $0.maxFrameRate >= Double(rate) }
                    }
                    guard let best = allowed.max(by: {
                        CMVideoFormatDescriptionGetDimensions($0.formatDescription).width < CMVideoFormatDescriptionGetDimensions($1.formatDescription).width
                    }) else { continue }
                    try camera.lockForConfiguration()
                    camera.activeFormat = best
                    camera.activeVideoMinFrameDuration = CMTime(value:1,timescale:Int32(rate))
                    camera.activeVideoMaxFrameDuration = camera.activeVideoMinFrameDuration
                    camera.unlockForConfiguration()
                    break
                }
                guard session.canAddOutput(output) else { throw RenderFailure("Видеовыход недоступен") }
                session.addOutput(output)
                output.alwaysDiscardsLateVideoFrames = true
                output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA]
                output.setSampleBufferDelegate(self,queue:queue)
                if let connection = output.connection(with:.video) {
                    if connection.isVideoOrientationSupported { connection.videoOrientation = orientation }
                    if connection.isVideoMirroringSupported {
                        connection.automaticallyAdjustsVideoMirroring = false
                        connection.isVideoMirrored = camera.position == .front && current.mirror
                    }
                }
            }
            session.startRunning(); running = session.isRunning
            show(running ? "" : "Камера занята. Попробуйте ещё раз.")
        } catch { running = false; show(error.localizedDescription) }
    }

    func setStream(_ on: Bool) {
        shareRevision += 1
        let token = shareRevision
        sharing = on; link = on ? "Подключение…" : ""
        queue.async {
            self.online = on
            guard on else { self.renderer?.stream.stop(); return }
            guard let stream = self.renderer?.stream else {
                DispatchQueue.main.async { if token == self.shareRevision { self.sharing = false; self.link = "Камера ещё не готова" } }
                return
            }
            stream.start { [weak self] message in
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.shareRevision == token else { return }
                    self.link = message
                }
            }
        }
    }

    func calibrate() {
        queue.async {
            self.reset(); self.clock.calibrate(CACurrentMediaTime())
        }
    }
    func toggle() {
        queue.async {
            if let action = self.clock.trigger(CACurrentMediaTime(),manual:true) { self.play(action) }
        }
    }
    private func play(_ action: Event) {
        if action == .capture { return }
        frozen = reading
        guard current.audio else { return }
        let sound: String
        switch current.mode {
        case .substitution where action == .out: sound = "vanish.MP3"
        case .teleport: sound = "teleport.MP3"
        case .crows: sound = action == .out ? "disappear.wav" : "appear.wav"
        default: return
        }
        guard let url = Bundle.main.url(forResource:sound,withExtension:nil) else { return }
        player = try? AVAudioPlayer(contentsOf:url); player?.play()
    }

    private func scan(_ frame: CVPixelBuffer,_ now: Double) {
        guard !choosing, !analyzing, now-lastAnalysis > 0.075, clock.phase != .calibrating else { return }
        analyzing = true; lastAnalysis = now
        let token = generation, mode = clock.mode
        recognition.async {
            let result = Result { try self.tracker.analyze(frame,mode:mode) }
            self.queue.async {
                self.analyzing = false
                guard token == self.generation else { return }
                switch result {
                case .success(let value):
                    self.warning = ""
                    self.reading = value
                    if !self.choosing, let action = self.clock.gesture(value.matches && self.current.gestures,CACurrentMediaTime()) { self.play(action) }
                case .failure(let error):
                    self.warning = error.localizedDescription
                    _ = self.clock.gesture(false,CACurrentMediaTime())
                }
            }
        }
    }

    func captureOutput(_ output: AVCaptureOutput,didOutput sampleBuffer: CMSampleBuffer,from connection: AVCaptureConnection) {
        guard running, let frame = CMSampleBufferGetImageBuffer(sampleBuffer), let layer, let renderer else { return }
        let now = CACurrentMediaTime()
        _ = clock.advance(now)
        if !clock.busy && clock.phase != .gone { frozen = nil }
        scan(frame,now)
        var pose = reading
        if let frozen { pose.body = frozen.body }
        if let frozen, clock.busy {
            pose.face = frozen.face
            if clock.phase == .leaving && clock.progress(now) > 0.16 && clock.mode == .crows {
                pose.mask = frozen.mask
            }
        }
        if clock.mode == .crows && clock.busy && clock.progress(now) <= 0.365 {
            (pose.left,pose.right) = eyes.locate(frame,near:pose.face)
        }
        do {
            try renderer.draw(layer:layer,frame:frame,reading:pose,clock:clock,now:now,flashes:current.flashes,quality:current.quality,liveRoom:current.liveRoom,sharing:online)
        } catch { show(error.localizedDescription); running = false; session.stopRunning(); return }
        frames += 1
        if now-lastFPS >= 1 {
            let fps = Int((Double(frames)/(now-lastFPS)).rounded())
            dimensions = "\(CVPixelBufferGetWidth(frame))×\(CVPixelBufferGetHeight(frame)) · \(fps) FPS"
            frames = 0; lastFPS = now
        }
        if !choosing && now-lastUI >= 0.08 {
            lastUI = now
            let snapshot = Status(phase:clock.phase,size:dimensions,seconds:max(0,Int(ceil(4-(now-clock.since)))),
                                  hands:reading.count,held:clock.held(now),progress:clock.progress(now),warning:warning)
            DispatchQueue.main.async { self.status = snapshot }
        }
    }
}
