import Foundation
import simd

typealias Point = SIMD2<Float>

func smooth(_ low: Float, _ high: Float, _ x: Float) -> Float {
    let t = min(1, max(0, (x - low)/(high - low)))
    return t*t*(3 - 2*t)
}
func clamp(_ x: Float, _ low: Float, _ high: Float) -> Float { min(high, max(low, x)) }
/// Frame-rate independent approach toward a target.
func ease(_ rate: Float, _ dt: Float) -> Float { 1 - exp(-rate*dt) }

/// An exactly integrated damped spring. It is stable at any frame rate.
struct Spring {
    var value: Float = 0
    var speed: Float = 0
    mutating func step(to target: Float, frequency w: Float, damping z: Float, _ dt: Float) {
        let x = value - target
        if z >= 1 {
            let b = speed + w*x, e = exp(-w*dt)
            value = target + (x + b*dt)*e
            speed = (b - w*(x + b*dt))*e
        } else {
            let d = w*sqrt(1 - z*z), e = exp(-z*w*dt)
            let c = cos(d*dt), s = sin(d*dt), k = (speed + z*w*x)/d
            value = target + e*(x*c + k*s)
            speed = e*((k*d - z*w*x)*c - (x*d + z*w*k)*s)
        }
    }
}

/// A sheet of springs over the illustration. Strokes and shoves ripple through it.
struct Fleece {
    static let side = 21
    var nodes = [SIMD4<Float>](repeating: .zero, count: side*side) // offset, velocity
    private let give: [Float]
    private let rest: [Point]
    private(set) var energy: Float = 0

    init(frame: SIMD4<Float>, give: (Point) -> Float) {
        var rest: [Point] = [], soft: [Float] = []
        for y in 0..<Self.side {
            for x in 0..<Self.side {
                let uv = Point(Float(x), Float(y))/Float(Self.side - 1)
                rest.append(frame.lowHalf + uv*frame.highHalf)
                soft.append(give(uv))
            }
        }
        self.rest = rest
        self.give = soft
    }

    /// Drag nearby fur along with the pointer.
    mutating func stroke(at p: Point, by motion: Point, radius: Float, gain: Float) {
        for i in nodes.indices {
            let d = rest[i] - p
            let w = exp(-simd_length_squared(d)/(radius*radius))*give[i]*gain
            nodes[i].z += motion.x*w
            nodes[i].w += motion.y*w
        }
        energy = 1
    }

    mutating func shove(_ impulse: Point) {
        for i in nodes.indices { nodes[i].z += impulse.x*give[i]; nodes[i].w += impulse.y*give[i] }
        energy = 1
    }

    mutating func step(_ dt: Float) {
        guard energy > 1e-4 else { return }
        let count = max(1, Int((dt*240).rounded(.up))), h = dt/Float(count), n = Self.side
        for _ in 0..<count {
            let old = nodes
            for y in 0..<n {
                for x in 0..<n {
                    let i = y*n + x, node = old[i]
                    let around = old[y*n + max(0, x - 1)].lowHalf + old[y*n + min(n - 1, x + 1)].lowHalf
                        + old[max(0, y - 1)*n + x].lowHalf + old[min(n - 1, y + 1)*n + x].lowHalf
                    let pull = -330*node.lowHalf + 560*(around - 4*node.lowHalf)
                    let v = (node.highHalf + pull*h)*(1 - 6.5*h)
                    var offset = node.lowHalf + v*h
                    let far = simd_length(offset)
                    if far > 9 { offset *= 9/far }
                    nodes[i] = SIMD4(lowHalf: offset, highHalf: v)
                }
            }
        }
        energy = nodes.reduce(0) { max($0, simd_length_squared($1.lowHalf) + 0.002*simd_length_squared($1.highHalf)) }
    }
}

struct Stroke {
    let point: Point // keyboard space
    let label: String
    let time: Double
    let code: UInt16
}

struct Particle {
    enum Kind { case heart, snooze, spark }
    let kind: Kind
    var at, velocity: Point
    var spin: Float
    let size: Float
    let life: Float
    var age: Float = 0
}

/// Everything the renderer needs for one frame.
struct CatPose {
    var yaw: Float = 0, pitch: Float = 0, roll: Float = 0
    var head = Point.zero, chest = Point.zero
    var breath: Float = 0
    var ears: [Float] = [0, 0], folds: [Float] = [0, 0]
    var gaze = Point.zero
    var pupil: Float = 0.3
    var lids: [Float] = [0, 0]
    var squint: Float = 0
    var wind: Float = 0
    var tail = [Float](repeating: 0, count: 9)
    var puff: Float = 0
    var lift: Float = 0, sway: Float = 0, lag: Float = 0, liftTail: Float = 0
    var kicks: [Float] = [0, 0]
    var deckHop: Float = 0, mouseHop: Float = 0
}

/// What the cat wants. Time and randomness come from outside so films are repeatable.
final class CatMind {
    struct Senses {
        var cursor = Point.zero
        var overCat = false
        var pressed = false
        var dragging = false
        var idle: Double = 0      // seconds since any input on this Mac
        var dark = false
    }
    enum Mood: String { case awake, playful, content, drowsy, asleep, startled }

    var rig: CatRig { didSet { hop() } }
    private(set) var pose = CatPose()
    private(set) var mood = Mood.awake
    private(set) var now: Double = 0
    private(set) var strokes: [Stroke] = []
    private(set) var particles: [Particle] = []
    private(set) var paws = [Point(63, 170), Point(161, 163)]
    private(set) var pawAngles: [Float] = [0, 0] // 0 rests on the desk, 1 reaches freely
    private(set) var mouse = Point(63, 173)
    private(set) var mousePressed: [Bool] = [false, false]
    private(set) var wheel: Float = 0
    private(set) var kneading: UInt16?
    private(set) var purr: Float = 0
    var seated: Fleece
    var hanging: Fleece
    /// Plays a key sound for physical strokes and for kneaded keys.
    var tapped: ((UInt16, Float) -> Void)?

    static let deckScale: Float = 0.65
    static func deckPoint(_ p: Point) -> Point { Point(80, 159) + (p - Point(50, 166))*deckScale }
    static let deckCenter = deckPoint(Point(148.5, 192))

    private var random: SplitMix
    private var lastCursor: Point?
    private var cursorVelocity = Point.zero
    private var mouseGoal = Point(63, 173)
    private var taps = [-100.0, -100.0]
    private var targets = [Point(95, 189), Point(191, 184)]
    private var typing = false
    private var nextUnknown = 0
    private var watchKeys = false
    private var typingCursor = Point.zero
    private var tempo: Float = 0
    private var yaw = Spring(), pitch = Spring(), roll = Spring()
    private var headX = Spring(), headY = Spring(), chestX = Spring(), chestY = Spring()
    private var earSprings = [Spring(), Spring()], foldSprings = [Spring(), Spring()]
    private var tailSprings = [Spring](repeating: Spring(), count: 9)
    private var lag = Spring(), liftTail = Spring(), kick = [Spring(), Spring()]
    private var swing: Float = 0, swingSpeed: Float = 0
    private var breathPhase: Float = 0
    private var tailPhase: Float = 0
    private var blinkStart = -10.0, nextBlink = 2.0, blinkTwice = false
    private var nextTwitch = 5.0
    private var glance = Point.zero, glanceUntil = -1.0, nextGlance = 6.0
    private var lidRest: Float = 0
    private var play: Float = 0, stroked: Float = 0, fright: Float = 0
    private var nextHeart = 0.0, nextSnooze = 0.0
    private var knock = -10.0
    private var shake = -10.0
    private var notice = -10.0
    private var swat: (side: Int, start: Double, aim: Point, hit: Bool)?
    private var nextSwat = 0.0
    private var kneadBeat = -1
    private var lifted = -10.0
    private var wasDragging = false
    private var sleepy: Float = 0

    init(rig: CatRig, seed: UInt64 = .random(in: 0 ... .max)) {
        self.rig = rig
        random = SplitMix(state: seed)
        seated = Fleece(frame: CatRig.frame) { uv in
            let planted = 1 - smooth(0.84, 0.98, uv.y)
            let tail = smooth(0.70, 0.86, uv.x)*smooth(0.3, 0.42, uv.y)
            let ruff = 0.5 + 0.5*smooth(0.36, 0.55, uv.y)
            return planted*max(ruff, 1.25*tail)
        }
        hanging = Fleece(frame: SIMD4(20, 2, 212, 212)) { uv in
            // The scruff, the arms and the keyboard stay put.
            let below = smooth(0.42, 0.95, uv.y)
            let deck = smooth(0.10, 0.17, abs(uv.x - 0.6))
            return below*(0.25 + 0.75*max(deck, smooth(0.68, 0.78, uv.y)))
        }
        pose.puff = 0
    }

    // MARK: Events

    func strike(code: UInt16, label: String?, at point: Point, cursor: Point) {
        let side = point.x < 147 ? 0 : 1
        targets[side] = point
        taps[side] = now
        typing = true
        watchKeys = true
        typingCursor = cursor
        tempo = min(1, tempo + 0.07)
        seated.shove(Point(side == 0 ? -2 : 2, 9))
        tapped?(code, 1)
        guard let label else { return }
        strokes.append(Stroke(point: point, label: label, time: now, code: code))
        if strokes.count > 6 { strokes.removeFirst() }
    }

    /// A key went down somewhere, but not which one. Keep the rhythm on alternating paws.
    func strikeUnknown(cursor: Point) {
        nextUnknown = 1 - nextUnknown
        let row = random.range(0, 1) < 0.5 ? Float(184) : 192
        let x = nextUnknown == 0 ? random.range(85, 130) : random.range(165, 210)
        strike(code: .max, label: "", at: Point(x, row), cursor: cursor)
    }

    func clearKeys() { strokes.removeAll(); typing = false; watchKeys = false }

    func click(_ button: Int, down: Bool) { mousePressed[button] = down }
    func scroll(_ amount: Float) { wheel += clamp(amount, -12, 12)*0.05 }

    /// Bang the desk.
    func bang() {
        knock = now
        fright = max(fright, 0.75)
        flick(0, 13); flick(1, 13)
        seated.shove(Point(0, -70))
    }

    func hop() { seated.shove(Point(0, -60)); chestY.speed -= 60; headY.speed -= 40; blinkStart = now }

    /// Something arrived above the cat's head.
    func hear() {
        notice = now
        glanceUntil = -1
        flick(0, 10); flick(1, 10)
    }

    private func flick(_ side: Int, _ speed: Float) { earSprings[side].speed += speed }

    // MARK: Frame

    func step(_ interval: Double, _ senses: Senses, drag: Point = .zero) {
        let dt = Float(min(0.08, max(0.0001, interval)))
        now += Double(dt)
        let time = Float(now.truncatingRemainder(dividingBy: 3600))
        let cursor = senses.cursor
        let motion = lastCursor.map { cursor - $0 } ?? .zero
        lastCursor = cursor
        cursorVelocity += (motion/dt - cursorVelocity)*ease(26, dt)
        let speed = simd_length(cursorVelocity)
        let moving = simd_length(motion) > 0.02

        updateMood(dt, senses, cursor: cursor, motion: motion, speed: speed)
        if senses.dragging != wasDragging { grab(senses.dragging) }
        wasDragging = senses.dragging
        updateLift(dt, senses.dragging, drag)

        // Typing holds the gaze on the keys until the pointer takes over.
        typing = now - taps.max()! < 0.32 && simd_distance(cursor, typingCursor) < 9
        // Hold through short pauses, such as picking a word in an input method.
        if now - taps.max()! > 1.2 || simd_distance(cursor, typingCursor) > 3 { watchKeys = false }
        tempo = max(0, tempo - dt*0.22)

        if moving && !senses.dragging {
            mouseGoal = simd_clamp(mouseGoal + motion*0.0975, Point(49, 160), Point(68, 182))
        }
        mouse += (mouseGoal - mouse)*ease(16, dt)

        updateHead(dt, cursor, moving: moving, time: time)
        updateFace(dt, senses)
        updateTail(dt)
        updatePaws(dt, cursor)

        if senses.overCat && moving && !senses.pressed {
            let push = simd_clamp(motion/dt, Point(-900, -900), Point(900, 900))
            seated.stroke(at: cursor, by: push*dt*16, radius: 17, gain: 1)
        }
        seated.step(dt)
        hanging.step(dt)
        pose.wind += (clamp(speed/2600, 0, 0.5) + 0.8*pose.lift - pose.wind)*ease(5, dt)

        strokes.removeAll { now - $0.time > 0.75 }
        for i in particles.indices {
            particles[i].age += dt
            particles[i].velocity.x += sin(time*3 + particles[i].size)*dt*9
            particles[i].at += particles[i].velocity*dt
        }
        particles.removeAll { $0.age >= $0.life }
    }

    private func updateMood(_ dt: Float, _ senses: Senses, cursor: Point, motion: Point, speed: Float) {
        // A long quiet spell sends the cat to sleep. Any input wakes it.
        let quiet = Float(senses.idle)
        let tired = smooth(45, 75, quiet)*0.45 + smooth(100, 125, quiet)*0.55
        if sleepy > 0.8 && tired < 0.1 { // woken
            shake = now + 0.25
            flick(0, 9); flick(1, 9)
        }
        sleepy += (tired - sleepy)*ease(tired < sleepy ? 7 : 0.8, dt)

        let travel = simd_length(motion)
        let petting = senses.overCat && !senses.pressed && !senses.dragging && speed > 12 && speed < 1500
        stroked = clamp(stroked + (petting ? min(travel, 7)*0.0045 : 0) - dt*(senses.overCat ? 0.05 : 0.22), 0, 1.25)
        purr += (smooth(0.35, 0.8, stroked) - purr)*ease(2.5, dt)

        // Quick darting movement in front of the paws is prey.
        let near = 1 - smooth(70, 150, simd_distance(cursor, Point(rig.middle.x, 135)))
        let bait = !senses.overCat && !senses.dragging && !typing && speed > 380
        play = clamp(play + (bait ? near*dt*min(speed/700, 1.8)*3.4 : 0) - dt*0.30, 0, 1.3)

        if speed > 5200 && simd_distance(cursor, rig.middle) < 80 && !senses.dragging { fright = 1 }
        fright = max(0, fright - dt*0.85)

        mood = fright > 0.5 ? .startled : purr > 0.4 ? .content : play > 0.55 ? .playful
            : sleepy > 0.85 ? .asleep : sleepy > 0.3 ? .drowsy : .awake

        if purr > 0.55 && now > nextHeart && pose.lift == 0 {
            nextHeart = now + Double(random.range(0.55, 1.0))
            emit(.heart, at: rig.middle + Point(random.range(-30, 30), -38), speed: Point(random.range(-6, 6), -23),
                 size: random.range(5, 8), life: 1.7)
        }
        if mood == .asleep && now > nextSnooze {
            nextSnooze = now + 1.5
            emit(.snooze, at: rig.middle + Point(30, -26), speed: Point(9, -13), size: random.range(4.5, 7), life: 2.8)
        }
    }

    private func emit(_ kind: Particle.Kind, at p: Point, speed: Point, size: Float, life: Float) {
        particles.append(Particle(kind: kind, at: p, velocity: speed, spin: random.range(-0.3, 0.3), size: size, life: life))
        if particles.count > 24 { particles.removeFirst() }
    }

    private func grab(_ held: Bool) {
        if held {
            lifted = now
            knock = -10
            swat = nil
            fright = max(fright, 0.6)
            hanging.shove(Point(0, 120))
            kick[0].speed = 14; kick[1].speed = -14
        } else {
            // Land with a thump and shake it off.
            knock = now + 0.05
            shake = now + 0.35
            chestY.speed += 150; headY.speed += 110
            seated.shove(Point(0, 150))
            flick(0, 8); flick(1, 8)
        }
    }

    private func updateLift(_ dt: Float, _ dragging: Bool, _ drag: Point) {
        pose.lift = dragging ? min(1, pose.lift + dt/0.13) : max(0, pose.lift - dt/0.16)
        guard pose.lift > 0 else {
            swing = 0; swingSpeed = 0; lag = Spring(); liftTail = Spring()
            pose.sway = 0; pose.lag = 0
            return
        }
        if dragging {
            // Horizontal travel imparts momentum around the grip, including on reversal.
            swingSpeed = clamp(swingSpeed + drag.x*0.052, -6.5, 6.5)
            hanging.shove(Point(-drag.x*2.4, -drag.y*3.2))
            if now - lifted > 1.4 && sin(now*1.3) > 0.93 { kick[0].speed += 40*dt; kick[1].speed -= 40*dt }
        }
        var body = Spring(value: swing, speed: swingSpeed)
        body.step(to: 0, frequency: 9.4, damping: 0.26, dt)
        swing = clamp(body.value, -0.46, 0.46)
        swingSpeed = swing == body.value ? body.speed : 0
        // Legs trail the ribs and the tail trails the legs.
        lag.step(to: -swingSpeed*0.055, frequency: 12, damping: 0.22, dt)
        liftTail.step(to: -swingSpeed*0.10 + 0.05*sin(Float(now)*2.4), frequency: 8, damping: 0.2, dt)
        for i in 0...1 {
            let paddle = 0.35*sin(Float(now)*7 + Float(i)*2.6)*smooth(0.2, 0.6, Float(now - lifted))*(1 - smooth(1.6, 2.6, Float(now - lifted)))
            kick[i].step(to: paddle, frequency: 15, damping: 0.25, dt)
            pose.kicks[i] = clamp(kick[i].value, -1, 1)
        }
        pose.sway = swing
        pose.lag = clamp(lag.value, -0.5, 0.5)
        pose.liftTail = clamp(liftTail.value, -0.5, 0.5)
    }

    private func updateHead(_ dt: Float, _ cursor: Point, moving: Bool, time: Float) {
        let eyes = rig.middle
        var target = cursor
        if watchKeys || kneading != nil { target = Self.deckCenter }
        else if now - notice < 2.2 { target = eyes + Point(4, -150) }
        else {
            // When nothing moves, look around the room and come back.
            if moving { nextGlance = now + Double(random.range(3.5, 7)); glanceUntil = -1 }
            if now > nextGlance {
                glance = eyes + Point(random.range(-260, 260), random.range(-90, 120))
                glanceUntil = now + Double(random.range(0.9, 2.4))
                nextGlance = glanceUntil + Double(random.range(2.5, 6))
                if random.range(0, 1) < 0.4 { blinkStart = now }
            }
            if now < glanceUntil { target = glance }
        }
        let d = target - eyes, far = simd_length(d)
        let turn = d/(far + 105)
        let awake = 1 - sleepy
        let crouch = smooth(0.35, 0.9, play)
        let nuzzle = purr
        // Eyes lead, the head follows, the chest arrives last.
        let aimYaw = clamp(turn.x*0.56, -0.46, 0.46)*awake
        let aimPitch = clamp(turn.y*0.44, -0.30, 0.30)*awake + 0.30*sleepy + (watchKeys ? 0.05 : 0) - 0.17*nuzzle - 0.10*fright
        var aimRoll = 0.10*turn.x*awake + 0.09*sleepy
        if nuzzle > 0.05 { aimRoll += clamp((cursor.x - eyes.x)/60, -1, 1)*0.13*nuzzle }
        if now - notice < 2.2 { aimRoll += 0.10 }
        let brisk: Float = sleepy > 0.3 ? 3.2 : fright > 0.4 ? 17 : 10
        yaw.step(to: aimYaw, frequency: brisk, damping: 0.82, dt)
        pitch.step(to: aimPitch, frequency: brisk, damping: 0.85, dt)
        roll.step(to: aimRoll, frequency: 7, damping: 0.75, dt)

        // Breath slows down in sleep and quickens with excitement.
        breathPhase += dt*(sleepy > 0.6 ? 1.35 : 2.0 + 2.2*max(play, fright) + 1.2*tempo)
        let wave = sin(breathPhase)
        pose.breath = (wave + 0.22*sin(2*breathPhase - 0.6))*(0.75 + 0.75*sleepy + 0.35*play)

        let wiggle = crouch*(swat == nil ? 1 : 0)*sin(Float(now)*17)*1.5
        let bob: Float = typing ? 2.6 + 1.2*tempo : 0
        chestX.step(to: turn.x*2.2*awake + wiggle + (nuzzle*clamp((cursor.x - eyes.x)/60, -1, 1)*2), frequency: 13, damping: 0.75, dt)
        chestY.step(to: bob + 3.5*crouch + 1.5*sleepy, frequency: 14, damping: 0.62, dt)
        headX.step(to: turn.x*3.2*awake + chestX.value*0.5, frequency: 9, damping: 0.8, dt)
        headY.step(to: bob*0.7 + 5.5*crouch + 9*sleepy - 1.5*nuzzle - 1.6*fright, frequency: 9, damping: 0.72, dt)

        let shaking = Float(now - shake)
        var rattle: Float = 0
        if shaking > 0 && shaking < 0.62 {
            let envelope = sin(.pi*shaking/0.62)
            rattle = sin(shaking*46)*envelope
            earSprings[0].speed += rattle*150*dt
            earSprings[1].speed -= rattle*150*dt
            seated.shove(Point(rattle*170*dt, 0))
        }
        let rumble = purr*sin(time*2 * .pi*23)*0.22
        pose.yaw = clamp(yaw.value + rattle*0.22, -0.55, 0.55)
        pose.pitch = pitch.value
        pose.roll = roll.value + rattle*0.16
        pose.head = Point(headX.value, headY.value + rumble)
        pose.chest = Point(chestX.value, chestY.value + rumble)

        // The head already covers part of the turn, so the eyes give some back.
        var gaze = d/max(62, far)
        gaze -= Point(pose.yaw/0.46, pose.pitch/0.5)*0.22
        gaze = simd_clamp(gaze, Point(-1, -0.95), Point(1, 1))
        pose.gaze += (gaze*awake - pose.gaze)*ease(29, dt)
    }

    private func updateFace(_ dt: Float, _ senses: Senses) {
        if now > nextBlink {
            blinkStart = now
            blinkTwice = random.range(0, 1) < 0.2
            nextBlink = now + Double(random.range(2.4, 7.5))
        }
        if blinkTwice && now - blinkStart > 0.24 { blinkStart = now; blinkTwice = false }
        let t = Float(now - blinkStart)
        let blink = t < 0.07 ? smooth(0, 0.07, t) : 1 - smooth(0.09, 0.22, t)

        // Half-closed when drowsy, with slow nods. Closed in sleep and in bliss.
        let nod = 0.12*sin(Float(now)*0.9)
        let drowse = smooth(0.12, 0.45, sleepy)*(0.5 + nod) + smooth(0.6, 0.95, sleepy)*0.62
        let bliss = smooth(0.1, 0.65, purr)*(0.90 + 0.10*smooth(-0.8, -0.4, sin(Float(now)*0.8)))
        let rest = clamp(max(drowse, bliss) - fright, 0, 1)
        lidRest += (rest - lidRest)*ease(rest < lidRest ? 12 : 4, dt)
        for i in 0...1 { pose.lids[i] = min(1, max(lidRest, blink)) }
        pose.squint += (0.85*purr + 0.25*smooth(0.5, 1, play) - pose.squint)*ease(5, dt)

        // Slits in daylight, saucers in the dark, on the hunt or in a fright.
        let open = clamp((senses.dark ? 0.40 : 0.25) + 0.34*max(smooth(0.2, 0.9, play), fright)
                         + 0.10*purr + 0.05*tempo + 0.012*sin(Float(now)*1.7), 0.18, 0.66)
        pose.pupil += (open - pose.pupil)*ease(open > pose.pupil ? 9 : 2.6, dt)

        if now > nextTwitch {
            flick(random.range(0, 1) < 0.5 ? 0 : 1, random.range(6, 11))
            nextTwitch = now + Double(random.range(3, 11))
        }
        let perk = Float(now - notice) < 2.2 ? Float(1) : 0
        for i in 0...1 {
            let side: Float = i == 0 ? -1 : 1
            // Each ear also swivels a little toward whatever the cat watches.
            let track = side*pose.yaw*0.22
            let swing = 0.30*fright + 0.17*sleepy + 0.20*purr - 0.09*perk - 0.06*play + track
            earSprings[i].step(to: swing, frequency: 24, damping: 0.34, dt)
            foldSprings[i].step(to: 0.9*fright + 0.30*sleepy + 0.42*purr - 0.12*perk, frequency: 18, damping: 0.6, dt)
            pose.ears[i] = clamp(earSprings[i].value, -0.35, 0.62)
            pose.folds[i] = clamp(foldSprings[i].value, -0.2, 1)
        }
    }

    private func updateTail(_ dt: Float) {
        let busy = max(play, 0.55*tempo)
        tailPhase += dt*(0.95*(1 - 0.6*sleepy) + 3.4*busy + 0.4*purr)
        let size = (0.055 + 0.055*busy + 0.03*purr)*(1 - 0.75*sleepy)
        for i in 1..<9 {
            let along = Float(i)/8
            let wave = size*(0.35 + 1.5*along*along)*sin(tailPhase - along*2.6)
            let tip = busy*0.13*along*along*along*sin(tailPhase*2.7)
            let lean = 0.018 + 0.03*purr*along - pose.chest.x*0.004
            tailSprings[i].step(to: wave + tip + lean, frequency: 13 - 6*along, damping: 0.42, dt)
        }
        var total: Float = 0
        for i in 0..<9 { total += tailSprings[i].value; pose.tail[i] = clamp(total, -0.5, 0.6) }
        pose.puff += (0.42*smooth(0.3, 0.9, fright) - pose.puff)*ease(fright > 0.3 ? 14 : 2, dt)
    }

    private func updatePaws(_ dt: Float, _ cursor: Point) {
        let knockAge = Float(now - knock)
        pose.deckHop = bounce(knockAge, 0.22, 6)
        pose.mouseHop = bounce(knockAge - 0.018, 0.29, 11)

        if swat == nil && play > 0.75 && now > nextSwat && !typing && pose.lift == 0 {
            let side = cursor.x < rig.middle.x ? 0 : 1
            let reach = simd_distance(cursor, rig.shoulders[side])
            if reach < 105 && cursor.y > rig.chin - 45 {
                swat = (side, now, cursor, false)
            }
        }
        // A satisfied cat makes biscuits on the keyboard.
        let kneads = purr > 0.75 && !typing && pose.lift == 0
        let beat = kneads ? Int(now/0.62) : -1
        if beat != kneadBeat {
            kneadBeat = beat
            kneading = beat < 0 ? nil : beat%2 == 0 ? 3 : 38 // F and J
            if let kneading { tapped?(kneading, 0.35) }
        }

        for side in 0...1 {
            let age = Float(now - taps[side])
            // Lift to travel, settle onto the key, then release.
            let raise = age < 0.055 ? 8*(1 - age/0.055) : 6*(1 - exp(-max(0, age - 0.085)*24))
            let key = Self.deckPoint(targets[side])
            let parked = Self.deckPoint(side == 0 ? Point(103, 170) : Point(175, 173))
            var goal = side == 0 && !typing ? mouse + Point(0, -4) : parked
            var rate: Float = typing ? 47 : 15
            var free: Float = 0
            if typing && age < 0.28 { goal = key + Point(0, -raise) }
            if kneads {
                let press = sin(Float(now/0.62)*Float.pi + (side == 0 ? 0 : Float.pi))
                goal = Self.deckPoint(side == 0 ? Point(118, 186) : Point(172, 186)) + Point(0, -5 - 5*press)
                rate = 13
            }
            if let current = swat, current.side == side {
                let t = Float(now - current.start)
                if t < 0.12 { // wind up
                    goal = rig.shoulders[side] + Point(side == 0 ? -20 : 20, 12)
                    free = 0.7; rate = 30
                } else if t < 0.34 {
                    if t < 0.24 { swat?.aim = cursor }
                    // Reach far enough to look like an arm, but not across the chest.
                    let from = rig.shoulders[side]
                    var d = current.aim - from
                    d.x = side == 0 ? min(d.x, 18) : max(d.x, -18)
                    let length = max(1, simd_length(d))
                    goal = from + d*(clamp(length, 46, 80)/length)
                    free = 1; rate = 42
                    if !current.hit && simd_distance(paws[side], cursor) < 13 {
                        swat?.hit = true
                        for _ in 0..<5 {
                            emit(.spark, at: cursor, speed: Point(random.range(-60, 60), random.range(-60, 40)), size: random.range(1.6, 3), life: 0.42)
                        }
                    }
                } else if t > 0.42 {
                    swat = nil
                    play *= current.hit ? 0.72 : 0.9
                    nextSwat = now + Double(random.range(0.12, 0.5))
                }
            }
            let greeting = Float(now - notice)
            if side == 1 && greeting < 1.7 && greeting > 0.15 && !typing && pose.lift == 0 {
                goal = rig.shoulders[1] + Point(38 + 9*sin(greeting*12), -46)
                free = 1; rate = 17
            }
            paws[side] += (goal - paws[side])*ease(rate, dt)
            pawAngles[side] += (free - pawAngles[side])*ease(24, dt)
        }
    }

    private func bounce(_ age: Float, _ duration: Float, _ height: Float) -> Float {
        guard age >= 0 else { return 0 }
        let phase = age/duration
        let t = phase < 1 ? phase : (phase - 1)/0.45
        guard t < 1 else { return 0 }
        return 4*t*(1 - t)*height*(phase < 1 ? 1 : 0.20)
    }
}

struct SplitMix {
    var state: UInt64
    mutating func range(_ low: Float, _ high: Float) -> Float {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return low + (high - low)*Float((z ^ (z >> 31)) >> 40)/Float(1 << 24)
    }
}
