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
