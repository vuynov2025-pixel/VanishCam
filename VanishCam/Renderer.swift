import Foundation
import MetalKit
import CoreVideo
import QuartzCore

struct RenderFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

private struct Mesh {
    let vertices: MTLBuffer
    let indices: MTLBuffer
    let count: Int

    init(_ name: String, on gpu: MTLDevice) throws {
        func load(_ ext: String) throws -> MTLBuffer {
            guard let url = Bundle.main.url(forResource: name, withExtension: ext) else {
                throw RenderFailure("Нет файла \(name).\(ext)")
            }
            let bytes = try Data(contentsOf: url)
            guard !bytes.isEmpty, let buffer = bytes.withUnsafeBytes({ (raw: UnsafeRawBufferPointer) -> MTLBuffer? in
                gpu.makeBuffer(bytes: raw.baseAddress!, length: raw.count, options: .storageModeShared)
            }) else { throw RenderFailure("Не удалось загрузить модель") }
            return buffer
        }
        vertices = try load("vertices")
        indices = try load("indices")
        count = indices.length / 4
    }
}

private struct Params {
    var stage, face, leftEye, rightEye, info: Vec
}

final class Renderer {
    private let gpu: MTLDevice
    private let commands: MTLCommandQueue
    private let cache: CVMetalTextureCache
    private let scene, wings, shards: MTLRenderPipelineState
    private let crow, feather: Mesh
    private let solid, translucent: MTLDepthStencilState
    private let wood, empty: MTLTexture
    private var plate, still, frozenMask, depth: MTLTexture?
    private let slots = DispatchSemaphore(value: 3)
    let stream = LocalStream()
    private var lastPacket = 0.0

    init(_ device: MTLDevice) throws {
        gpu = device
        var tmp: CVMetalTextureCache?
        guard let queue = device.makeCommandQueue(), let lib = device.makeDefaultLibrary(),
              CVMetalTextureCacheCreate(nil,nil,device,nil,&tmp) == kCVReturnSuccess, let tmp else {
            throw RenderFailure("Не удалось запустить Metal")
        }
        commands = queue; cache = tmp
        func pipeline(_ vertex: String, _ fragment: String, blend: Bool) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = lib.makeFunction(name: vertex)
            d.fragmentFunction = lib.makeFunction(name: fragment)
            d.depthAttachmentPixelFormat = .depth32Float
            let a = d.colorAttachments[0]!
            a.pixelFormat = .bgra8Unorm
            a.isBlendingEnabled = blend
            a.sourceRGBBlendFactor = .sourceAlpha
            a.destinationRGBBlendFactor = .oneMinusSourceAlpha
            a.sourceAlphaBlendFactor = .one
            a.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try device.makeRenderPipelineState(descriptor: d)
        }
        scene = try pipeline("plane","scene",blend:false)
        wings = try pipeline("wings","plumage",blend:true)
        shards = try pipeline("shards","fleck",blend:true)
        let ds = MTLDepthStencilDescriptor()
        ds.depthCompareFunction = .lessEqual
        ds.isDepthWriteEnabled = true
        guard let write = device.makeDepthStencilState(descriptor: ds) else { throw RenderFailure("Ошибка глубины") }
        solid = write; ds.isDepthWriteEnabled = false
        guard let read = device.makeDepthStencilState(descriptor: ds) else { throw RenderFailure("Ошибка глубины") }
        translucent = read
        crow = try Mesh("crow",on:device); feather = try Mesh("feather",on:device)
        guard let url = Bundle.main.url(forResource:"substitution_log",withExtension:"png"),
              let black = device.makeTexture(descriptor: MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.r8Unorm,width:1,height:1,mipmapped:false)) else {
            throw RenderFailure("Нет текстуры подмены")
        }
        var zero: UInt8 = 0
        black.replace(region: MTLRegionMake2D(0,0,1,1), mipmapLevel:0, withBytes:&zero, bytesPerRow:1)
        empty = black
        wood = try MTKTextureLoader(device:device).newTexture(URL:url,options:[.SRGB:false])
    }
    func reset() { plate = nil; still = nil; frozenMask = nil; depth = nil; CVMetalTextureCacheFlush(cache,0) }

    private func view(_ frame: CVPixelBuffer, _ format: MTLPixelFormat, _ refs: inout [CVMetalTexture]) -> MTLTexture? {
        var wrapper: CVMetalTexture?
        let w = CVPixelBufferGetWidth(frame), h = CVPixelBufferGetHeight(frame)
        if CVMetalTextureCacheCreateTextureFromImage(nil,cache,frame,nil,format,w,h,0,&wrapper) == kCVReturnSuccess,
           let wrapper, let texture = CVMetalTextureGetTexture(wrapper) {
            refs.append(wrapper); return texture
        }
        // Some Vision masks have no IOSurface backing.
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:format,width:w,height:h,mipmapped:false)
        desc.storageMode = .shared
        guard let result = gpu.makeTexture(descriptor:desc) else { return nil }
        CVPixelBufferLockBaseAddress(frame,.readOnly)
        defer { CVPixelBufferUnlockBaseAddress(frame,.readOnly) }
        guard let ptr = CVPixelBufferGetBaseAddress(frame) else { return nil }
        result.replace(region:MTLRegionMake2D(0,0,w,h),mipmapLevel:0,withBytes:ptr,bytesPerRow:CVPixelBufferGetBytesPerRow(frame))
        return result
    }
    private func duplicate(_ source: MTLTexture, _ buffer: MTLCommandBuffer) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:source.pixelFormat,width:source.width,height:source.height,mipmapped:false)
        d.storageMode = .private; d.usage = .shaderRead
        guard let copy = gpu.makeTexture(descriptor:d), let blit = buffer.makeBlitCommandEncoder() else { return nil }
        blit.copy(from:source,sourceSlice:0,sourceLevel:0,sourceOrigin:MTLOrigin(x:0,y:0,z:0),
                  sourceSize:MTLSize(width:source.width,height:source.height,depth:1),
                  to:copy,destinationSlice:0,destinationLevel:0,destinationOrigin:MTLOrigin(x:0,y:0,z:0))
        blit.endEncoding()
        return copy
    }

    func draw(layer: CAMetalLayer, frame: CVPixelBuffer, reading: Reading, clock: Timeline,
              now: Double, flashes: Bool, quality: Int, liveRoom: Bool, sharing: Bool) throws {
        guard slots.wait(timeout:.now()) == .success else { return }
        var committed = false
        defer { if !committed { slots.signal() } }
        var refs = [CVMetalTexture]()
        guard let cb = commands.makeCommandBuffer(), let live = view(frame,.bgra8Unorm,&refs) else { throw RenderFailure("Нет видеотекстуры") }
        let mask = reading.mask.flatMap { view($0,.r8Unorm,&refs) } ?? empty
        guard let drawable = layer.nextDrawable() else { return }
        let dst = drawable.texture
        if clock.hasPlate && plate == nil { plate = duplicate(live,cb) }
        if !clock.hasPlate { plate = nil }
        if clock.phase == .leaving && still == nil {
            still = duplicate(live,cb); frozenMask = duplicate(mask,cb)
        } else if clock.phase != .leaving { still = nil; frozenMask = nil }
        if depth?.width != dst.width || depth?.height != dst.height {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.depth32Float,width:dst.width,height:dst.height,mipmapped:false)
            d.storageMode = .private; d.usage = .renderTarget
            depth = gpu.makeTexture(descriptor:d)
        }
        guard let depth else { throw RenderFailure("Недостаточно памяти для кадра") }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = dst
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        guard let enc = cb.makeRenderCommandEncoder(descriptor:pass) else { throw RenderFailure("Нет кодировщика Metal") }
        let progress = Float(clock.progress(now))
        var params = Params(stage:Vec(Float(clock.mode.rawValue),progress,Float(live.width)/Float(live.height),flashes ? 1:0),
                            face:reading.face,leftEye:reading.left,rightEye:reading.right,
                            info:Vec(clock.phase == .returning ? 1:0,Float(live.width),Float(live.height),liveRoom && reading.mask != nil ? 1:0))
        let bytes = MemoryLayout<Params>.stride
        enc.setVertexBytes(&params,length:bytes,index:0)
        enc.setFragmentBytes(&params,length:bytes,index:0)
        enc.setRenderPipelineState(scene)
        let freeze = clock.mode == .particles || clock.mode == .teleport
        enc.setFragmentTexture(freeze ? (still ?? live) : live,index:0)
        enc.setFragmentTexture(plate ?? live,index:1)
        enc.setFragmentTexture(freeze ? (frozenMask ?? mask) : mask,index:2)
        enc.setFragmentTexture(wood,index:3)
        enc.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3)
        if clock.mode == .particles && clock.phase == .leaving {
            enc.setRenderPipelineState(shards)
            enc.setVertexTexture(still ?? live,index:0); enc.setVertexTexture(frozenMask ?? mask,index:1)
            enc.drawPrimitives(type:.triangleStrip,vertexStart:0,vertexCount:4,instanceCount:14400)
        }
        if clock.mode == .crows && clock.busy && progress > 0.16 {
            enc.setRenderPipelineState(wings)
            func flock(_ mesh: Mesh, _ count: Int, _ loose: Float, _ trail: Float) {
                var flags = Point(loose,trail)
                enc.setVertexBuffer(mesh.vertices,offset:0,index:1)
                enc.setVertexBytes(&flags,length:MemoryLayout<Point>.stride,index:2)
                enc.setDepthStencilState(trail == 0 ? solid : translucent)
                enc.drawIndexedPrimitives(type:.triangle,indexCount:mesh.count,indexType:.uint32,indexBuffer:mesh.indices,indexBufferOffset:0,instanceCount:count)
            }
            let count = [14,27,42][quality]
            if progress < 0.81 {
                flock(crow,count,0,0)
                if quality > 0 { flock(crow,count,0,1) }
                if quality > 1 { flock(crow,count,0,2) }
            }
            flock(feather,count*5,1,0)
        }
        enc.endEncoding()
        let packet: MTLTexture?
        if sharing && now-lastPacket >= 1.0/24 && stream.reserveFrame() {
            lastPacket = now; packet = duplicate(dst,cb)
            if packet == nil { stream.dropFrame() }
        } else { packet = nil }
        let keep = refs
        cb.addCompletedHandler { [stream,slots] _ in
            withExtendedLifetime(keep) {}
            if let packet { stream.encode(packet) }
            slots.signal()
        }
        cb.present(drawable); committed = true; cb.commit()
    }
}
