// swiftc VanishCam/Timeline.swift VanishCam/Gestures.swift Tests/main.swift -o /tmp/vanish-tests && /tmp/vanish-tests
for mode in Effect.allCases {
    var s = Timeline()
    s.select(mode)
    precondition(s.trigger(0,manual:true) == nil)
    s.calibrate(1)
    precondition(s.advance(4.99) == nil)
    precondition(s.advance(5) == .capture)
    if mode == .teleport {
        precondition(s.trigger(5,manual:true) == nil)
        precondition(s.gesture(true,5) == nil)
        precondition(s.gesture(false,5.75) == nil)
        precondition(s.gesture(true,6) == nil)
    }
    precondition(s.gesture(true,7) == .out)
    precondition(s.gesture(true,7.01) == nil)
    precondition(abs(s.progress(7 + mode.duration/2) - 0.5) < 0.001)
    _ = s.advance(13)
    precondition(s.phase == .gone && s.gesture(true,13) == nil)
    _ = s.gesture(false,13.2); _ = s.gesture(false,13.6)
    if mode == .teleport { _ = s.gesture(true,14) }
    precondition(s.trigger(15,manual: !mode.reversible) == .back)
    _ = s.advance(20)
    precondition(s.phase == .ready)
    s.clear()
    precondition(!s.hasPlate)
    print("OK",mode.name)
}

func hand(_ x: Float, y: Float = 0.62, gap: Float = 0.025, folded: Bool = false) -> Hand {
    Hand(wrist:Point(x,y+0.07),center:Point(x,y),index:Point(x-gap/2,y-0.1),
         middle:Point(x+gap/2,y-0.1),size:0.1,contacts:[Point(x,y)],two:true,folded:folded)
}
let face = Vec(0.5,0.36,0.2,0.28)
let scale = Point(1,1)
let pair = [hand(0.48),hand(0.52)]
for mode in [Effect.crows,.substitution] {
    precondition(Gestures.matches(mode,pair,face,scale))
    precondition(!Gestures.matches(mode,[hand(0.4),hand(0.8)],face,scale))
    precondition(!Gestures.matches(mode,[hand(0.48)],face,scale))
}
precondition(!Gestures.matches(.crows,[hand(0.2),hand(0.21)],face,scale))
precondition(Gestures.matches(.teleport,[hand(0.5,y:0.36)],face,scale))
precondition(!Gestures.matches(.teleport,pair,face,scale))
for mode in [Effect.particles,.vanish] {
    precondition(Gestures.matches(mode,[hand(0.5,gap:0.09,folded:true)],face,scale))
    precondition(!Gestures.matches(mode,pair,face,scale))
}
print("OK gestures")

// All source/destination combinations, including an in-flight transition.
for source in Effect.allCases {
    for dest in Effect.allCases {
        var scene = Timeline()
        scene.select(source)
        scene.calibrate(0)
        scene.select(dest)
        precondition(scene.phase == .calibrating)
        precondition(scene.advance(4.01) == .capture)
        scene.select(source)
        _ = scene.gesture(false, 4.1)
        _ = scene.gesture(false, 4.5)
        if source == .teleport { _ = scene.gesture(true,5) }
        precondition(scene.gesture(true,6.1) == .out)
        scene.select(dest)
        precondition(scene.mode == dest && scene.phase == .ready && scene.hasPlate)
        precondition(scene.gesture(true,6.2) == nil)
        _ = scene.gesture(false,6.3)
        _ = scene.gesture(false,6.65)
        if dest == .teleport { _ = scene.gesture(true,7) }
        precondition(scene.gesture(true,8.1) == .out)
        _ = scene.advance(14)
        scene.select(source)
        precondition(scene.phase == .ready && scene.mode == source)
    }
}
print("OK 25 mode pairs")
let contour: [Point] = [Point(60,40),Point(80,34),Point(100,40),Point(80,46)]
func testEye(_ outline: [Point], _ pupil: Point?) -> EyeFit {
    EyeFit.locate(contour:outline,pupil:pupil,picture:Point(200,100)) { x,y in
        let dx = x - 82, dy = y - 40
        return dx*dx + dy*dy < 12 ? 0.08 : 0.85
    }
}
let open = testEye(contour,Point(80,40))
precondition(open.iris.x > 0.40 && open.iris.x <= 0.413 && open.iris.w == 1)
precondition(testEye(contour,nil).iris.w == 0)
precondition(testEye(contour,Point(80,24)).iris.w == 0)
precondition(testEye([Point(60,40),Point(80,39),Point(100,40),Point(80,41)],Point(80,40)).iris.w == 0)
let tilted = contour.map { Point($0.x, $0.y+($0.x-80)*0.4) }
let roll = testEye(tilted, Point(80,40))
precondition(roll.iris.w == 1 && roll.arc.x > 0.34)
print("OK pupil refinement, blink, missing, invalid, tilted lids")
