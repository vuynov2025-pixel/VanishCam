import Foundation
import Vision
import CoreVideo
import simd

struct Reading {
    var mask: CVPixelBuffer?
    var face = Vec(0.5, 0.36, 0, 0)
    var left = Vec.zero
    var right = Vec.zero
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
    private let faces = VNDetectFaceLandmarksRequest()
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
        let h = (hands.results ?? []).compactMap { Hand($0, scale) }
        r.count = h.count
        if (mode == .crows || mode == .teleport), let f = faces.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }) {
            let b = f.boundingBox
            r.face = Vec(Float(b.midX),Float(1 - b.midY),Float(b.width),Float(b.height))
            func eye(_ outline: VNFaceLandmarkRegion2D?, _ pupil: VNFaceLandmarkRegion2D?) -> Vec {
                guard let outline, outline.pointCount >= 4 else { return .zero }
                let points = outline.normalizedPoints
                let low = points.map { $0.x }.min() ?? 0
                let high = points.map { $0.x }.max() ?? 0
                let y = points.map { $0.y }.reduce(0,+) / CGFloat(points.count)
                let p = pupil?.normalizedPoints.first ?? CGPoint(x:(low+high)/2,y:y)
                return Vec(Float(b.minX + p.x*b.width),Float(1 - b.minY - p.y*b.height),
                           Float((high-low)*b.width) * scale.x * 0.21,1)
            }
            r.left = eye(f.landmarks?.leftEye, f.landmarks?.leftPupil)
            r.right = eye(f.landmarks?.rightEye, f.landmarks?.rightPupil)
        }
        r.matches = Gestures.matches(mode,h,r.face,scale)
        return r
    }
}
