typealias Point = SIMD2<Float>
typealias Vec = SIMD4<Float>


func separation(_ a: Point, _ b: Point) -> Float {
    let v = a - b
    return (v.x*v.x+v.y*v.y).squareRoot()
}

struct Hand {
    let wrist, center, index, middle: Point
    let size: Float
    let contacts: [Point]
    let two, folded: Bool
}

enum Gestures {
    static func matches(_ mode: Effect, _ h: [Hand], _ face: Vec, _ scale: Point) -> Bool {
        switch mode {
        case .vanish, .particles:
            return h.contains { $0.two && $0.folded && separation($0.index,$0.middle) > $0.size*0.34 }
        case .teleport:
            let target = Point(face.x*scale.x, face.y-face.w*0.36)
            return face.w > 0 && h.contains {
                $0.two && separation($0.index,$0.middle) < $0.size*0.57 &&
                    separation(($0.index+$0.middle)/2,target) < face.w*0.45
            }
        case .substitution, .crows:
            guard h.count == 2 else { return false }
            let a = h[0], b = h[1], mid = (a.center + b.center) / 2
            let s = (a.size + b.size)*0.5
            guard max(a.size,b.size) < 2.5*min(a.size,b.size),
                  separation(a.center,b.center) < 1.55*s,
                  a.contacts.contains(where: { x in b.contacts.contains { separation(x,$0) < 0.49*s } }) else { return false }
            if mode == .substitution {
                return a.two && b.two && a.middle.y < a.wrist.y && b.middle.y < b.wrist.y
            } else {
                let tolerance = max(0.17, face.z*scale.x*1.1)
                return abs(mid.x - face.x*scale.x) < tolerance && mid.y > face.y && mid.y < 0.94
            }
        }
    }
}
