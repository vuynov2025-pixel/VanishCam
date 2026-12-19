import Foundation
import Vision
import CoreVideo
import simd

struct Reading {
    var mask: CVPixelBuffer?
    var body = Vec(0.18,0.12,0.64,0.88)
    var face = Vec(0.5, 0.36, 0, 0)
    var left = EyeFit()
    var right = EyeFit()
    var matches = false
    var count = 0
}

extension Hand {
    init?(_ observation: VNHumanHandPoseObservation, _ scale: Point) {
        typealias J = VNHumanHandPoseObservation.JointName
        func point(_ key: J) -> Point? {
            guard let p = try? observation.recognizedPoint(key), p.confidence > 0.18 else { return nil }
            return Point(Float(p.location.x), 1 - Float(p.location.y)) * scale
        }
        guard let w = point(.wrist), let i = point(.indexTip), let m = point(.middleTip),
              let a = point(.indexMCP), let b = point(.middleMCP), let c = point(.littleMCP) else { return nil }
        wrist = w; index = i; middle = m
        center = (w + a + b + c) / 4
        size = max(distance(w, b), distance(a, c), 0.01)
        let keys: [J] = [.thumbTip,.indexTip,.middleTip,.ringTip,.littleTip,.indexMCP,.middleMCP,.ringMCP,.littleMCP]
        contacts = keys.compactMap(point)
        func long(_ tip: J, _ joint: J) -> Bool {
            guard let t = point(tip), let p = point(joint) else { return false }
            return distance(w,t) > distance(w,p) * 1.14
        }
        two = long(.indexTip,.indexPIP) && long(.middleTip,.middlePIP)
        folded = !long(.ringTip,.ringPIP) && !long(.littleTip,.littlePIP)
    }
}

final class Tracker {
    private let person = VNGeneratePersonSegmentationRequest()
    private let hands = VNDetectHumanHandPoseRequest()
    private let faces = VNDetectFaceRectanglesRequest()
    init() {
        person.qualityLevel = .balanced
        person.outputPixelFormat = kCVPixelFormatType_OneComponent8
        hands.maximumHandCount = 2
    }

    // Work in image-height units so thresholds are independent of rotation.
    func analyze(_ frame: CVPixelBuffer, mode: Effect) throws -> Reading {
        let scale = Point(Float(CVPixelBufferGetWidth(frame)) / Float(CVPixelBufferGetHeight(frame)), 1)
        let handler = VNImageRequestHandler(cvPixelBuffer: frame, orientation: .up, options: [:])
        var requests: [VNRequest] = [hands, person]
        if mode == .crows || mode == .teleport { requests.append(faces) }
        try handler.perform(requests)
        var r = Reading()
        r.mask = person.results?.first?.pixelBuffer
        if let m = r.mask, CVPixelBufferLockBaseAddress(m,.readOnly) == kCVReturnSuccess {
            defer { CVPixelBufferUnlockBaseAddress(m,.readOnly) }
            if let bytes = CVPixelBufferGetBaseAddress(m)?.assumingMemoryBound(to:UInt8.self) {
                let w = CVPixelBufferGetWidth(m), h = CVPixelBufferGetHeight(m)
                let row = CVPixelBufferGetBytesPerRow(m)
                var x0 = w, y0 = h, x1 = 0, y1 = 0
                for y in stride(from:0,to:h,by:3) {
                    for x in stride(from:0,to:w,by:3) where bytes[y*row+x] > 115 {
                        x0 = min(x0,x); y0 = min(y0,y)
                        x1 = max(x1,x); y1 = max(y1,y)
                    }
                }
                if x1-x0 > 8 && y1-y0 > 8 {
                    r.body = Vec(Float(x0),Float(y0),Float(x1-x0),Float(y1-y0)) / Vec(Float(w),Float(h),Float(w),Float(h))
                }
            }
        }
        let h = (hands.results ?? []).compactMap { Hand($0, scale) }
        r.count = h.count
        if (mode == .crows || mode == .teleport), let f = faces.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }) {
            let b = f.boundingBox
            r.face = Vec(Float(b.midX),Float(1 - b.midY),Float(b.width),Float(b.height))
        }
        r.matches = Gestures.matches(mode,h,r.face,scale)
        return r
    }
}

// Separate request owned only by the camera queue. The color pass and
// landmarks consume the exact same CVPixelBuffer, even during head motion.
final class EyeLocator {
    private let request = VNDetectFaceLandmarksRequest()
    func locate(_ pixel: CVPixelBuffer, near anchor: Vec) -> (EyeFit, EyeFit) {
        let hidden = (EyeFit(),EyeFit())
        let w = CVPixelBufferGetWidth(pixel), h = CVPixelBufferGetHeight(pixel)
        let size = Point(Float(w),Float(h))
        let handler = VNImageRequestHandler(cvPixelBuffer:pixel,orientation:.up,options:[:])
        do { try handler.perform([request]) } catch { return hidden }
        func score(_ f: VNFaceObservation) -> Float {
            let b = f.boundingBox
            let pos = Point(Float(b.midX),Float(1-b.midY))
            return separation(pos,Point(anchor.x,anchor.y)) - Float(b.width)*0.25
        }
        guard let face = request.results?.min(by:{ score($0) < score($1) }),
              let marks = face.landmarks, face.confidence >= 0.45 else { return hidden }
        let rect = face.boundingBox
        func project(_ p: CGPoint) -> Point {
            let x = Float(rect.minX + p.x*rect.width)
            let y = Float(1 - rect.minY - p.y*rect.height)
            return Point(x,y)*size
        }
        guard CVPixelBufferLockBaseAddress(pixel,.readOnly) == kCVReturnSuccess else { return hidden }
        defer { CVPixelBufferUnlockBaseAddress(pixel,.readOnly) }
        guard let address = CVPixelBufferGetBaseAddress(pixel) else { return hidden }
        let base = address.assumingMemoryBound(to:UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(pixel)
        func fit(_ region: VNFaceLandmarkRegion2D?,_ pupil: VNFaceLandmarkRegion2D?) -> EyeFit {
            guard let region, let point = pupil?.normalizedPoints.first else { return EyeFit() }
            return EyeFit.locate(contour:region.normalizedPoints.map(project),pupil:project(point),picture:size) { x,y in
                let offset = y*stride+x*4
                let l = Int(base[offset]) + 2*Int(base[offset+1]) + Int(base[offset+2])
                return Float(l)/1020
            }
        }
        return (fit(marks.leftEye,marks.leftPupil),fit(marks.rightEye,marks.rightPupil))
    }
}
