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

// Eye geometry is computed in pixels. Tilt must not depend on image aspect.
struct EyeFit {
    var iris = Vec.zero
    var lid = Vec.zero
    var arc = Vec.zero
    static func locate(contour: [Point], pupil: Point?, picture: Point,
                       brightness: (Int,Int) -> Float) -> EyeFit {
        guard let pupil, contour.count >= 4, picture.x > 0, picture.y > 0 else { return EyeFit() }
        var a = contour[0], b = a, width: Float = 0
        for s in contour {
            for e in contour {
                let w = separation(s,e)
                if w > width { width = w; a = s; b = e }
            }
        }
        guard width >= 9 else { return EyeFit() }
        if a.x > b.x { swap(&a,&b) }
        let axis = (b-a)/width
        let up = Point(-axis.y,axis.x)
        func dot2(_ v: Point,_ u: Point) -> Float { v.x*u.x + v.y*u.y }
        let center = (a+b)*0.5
        let heights = contour.map { dot2($0-center,up) }
        let top = -(heights.min() ?? 0), bottom = heights.max() ?? 0
        let half = width*0.5
        guard top+bottom > width*0.105, top+bottom < width*0.66 else { return EyeFit() }
        let x = dot2(pupil-center,axis), y = dot2(pupil-center,up)
        guard abs(x) < half*0.89, y > -top-0.04*width, y < bottom+0.04*width else { return EyeFit() }
        let radius = width*0.187
        let range = max(1,Int(radius*0.95))
        var weight: Float = 0, weighted = Point.zero
        for j in -range...range {
            for i in -range...range {
                let offset = Point(Float(i),Float(j))
                let relative = dot2(offset,offset)/(radius*radius)
                if relative >= 1 { continue }
                let pos = pupil+offset
                let xx = dot2(pos-center,axis)/half
                let yy = dot2(pos-center,up)
                let shape = max(0,1-xx*xx)
                guard yy > -top*shape*0.82, yy < bottom*shape*0.82,
                      pos.x >= 0, pos.y >= 0, pos.x < picture.x, pos.y < picture.y else { continue }
                let dark = 1 - brightness(Int(pos.x),Int(pos.y))
                let score = dark*dark*dark*(1-relative)
                weighted += offset*score; weight += score
            }
        }
        var adjustment = weighted / max(weight,0.001)
        adjustment *= min(1,0.32*radius / max(0.001,separation(adjustment,.zero)))
        let uv = (pupil+adjustment)/picture
        let origin = center/picture
        return EyeFit(iris:Vec(uv.x,uv.y,radius/picture.y,1),
                      lid:Vec(origin.x,origin.y,half/picture.y,axis.x),
                      arc:Vec(axis.y,top/picture.y,bottom/picture.y,0))
    }
}
