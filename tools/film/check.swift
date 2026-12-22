import Foundation
import Metal

/// Behaviour and stability checks. Exits non-zero on the first broken promise.
func check() {
    var failures = 0
    func expect(_ ok: Bool, _ what: String) {
        print(ok ? "ok    " : "FAIL  ", what)
        if !ok { failures += 1 }
    }
    func moods(_ name: String, rate: Double = 120) -> (Set<CatMind.Mood>, CatMind) {
        var seen: Set<CatMind.Mood> = [], last: CatMind!
        play(scenes[name]!, .ragdoll, rate: rate) { _, mind in seen.insert(mind.mood); last = mind }
        return (seen, last)
    }
    expect(CatRig.all.count == CatStyle.allCases.count, "every cat has a rig")
    for (style, rig) in CatRig.all where rig.eyes.contains(where: { $0.radii.x < 3 || $0.radii.x > 9 }) { expect(false, "\(style) eye size") }
    expect(moods("pet").0.contains(.content), "stroking makes the cat content")
    expect(moods("sleep").0.contains(.asleep), "a quiet Mac puts the cat to sleep")
    expect(moods("sleep").1.mood == .awake, "input wakes it")
    expect(moods("hunt").0.contains(.playful), "darting movement starts a hunt")
    expect(moods("startle").0.contains(.startled), "a bang on the desk startles it")
    expect(moods("follow").0 == [.awake], "ordinary pointer movement stays calm")
    var reached = false
    play(scenes["hunt"]!, .ragdoll) { _, mind in if mind.particles.contains(where: { $0.kind == .spark }) { reached = true } }
    expect(reached, "a swat reaches the pointer")
    // From the second key on, slow typing must keep the eyes down and move both paws.
    var down = true, low: [Float] = [400, 400], high: [Float] = [0, 0]
    play(scenes["rhythm"]!, .ragdoll) { t, mind in
        guard t > 1 else { return }
        down = down && mind.pose.gaze.y > 0.3
        for i in 0...1 { low[i] = min(low[i], mind.paws[i].y); high[i] = max(high[i], mind.paws[i].y) }
    }
    expect(down, "eyes stay on the keys between slow keystrokes")
    expect((0...1).allSatisfy { high[$0] - low[$0] > 4 }, "both paws tap without key access")
    // The same scene must land in the same place at any refresh rate.
    for name in ["right", "lift", "type"] {
        let slow = moods(name, rate: 30).1.pose, fast = moods(name, rate: 120).1.pose
        expect(abs(slow.yaw - fast.yaw) < 0.03 && abs(slow.head.y - fast.head.y) < 0.8, "\(name) agrees at 30 and 120 Hz")
    }
    // Abuse: huge steps and wild input must never blow up.
    let mind = CatMind(rig: CatRig.all[.sphynx]!, seed: 3)
    var noise = SplitMix(state: 5), sane = true
    for i in 0..<6000 {
        var s = CatMind.Senses()
        s.cursor = Point(noise.range(-3000, 3000), noise.range(-3000, 3000))
        s.overCat = i%3 == 0; s.dragging = i%400 > 250; s.pressed = s.dragging; s.idle = i%900 > 500 ? 200 : 0
        if i%50 == 0 { mind.bang() }
        mind.step(Double(noise.range(0, 2)), s, drag: Point(noise.range(-500, 500), noise.range(-500, 500)))
        let p = mind.pose
        sane = sane && [p.yaw, p.pitch, p.roll, p.head.x, p.head.y, p.chest.y, p.sway, p.lag].allSatisfy { $0.isFinite && abs($0) < 60 }
        sane = sane && mind.seated.nodes.allSatisfy { abs($0.x) < 10 && abs($0.y) < 10 }
        sane = sane && mind.paws.allSatisfy { abs($0.x) < 400 && abs($0.y) < 400 }
    }
    expect(sane, "random abuse stays bounded")

    let sound = CatSound.render(seconds: 3, purr: 1)
    let tail = sound.suffix(96000), peak = tail.map(abs).max()!, power = sqrt(tail.map { $0*$0 }.reduce(0, +)/Float(tail.count))
    expect(peak < 0.98 && power > 0.01, String(format: "purr level peak %.2f rms %.3f", peak, power))
    let envelope = stride(from: 0, to: 96000, by: 240).map { i in tail.dropFirst(i).prefix(240).map(abs).reduce(0, +) }
    let mean = envelope.reduce(0, +)/Float(envelope.count)
    let beats = zip(envelope, envelope.dropFirst()).filter { $0 < mean && $1 >= mean }.count
    expect((36...64).contains(beats), "purr beats \(beats/2) times a second")

    let start = Date()
    var steps = 0
    play(scenes["pet"]!, .ragdoll) { _, _ in steps += 1 }
    print(String(format: "      thinking: %.3f ms a frame", -start.timeIntervalSinceNow*1000/Double(steps)))
    // Encoding is what the main thread pays for each frame on screen.
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 498, height: 420, mipmapped: false)
    d.usage = .renderTarget; d.storageMode = .private
    let target = renderer.device.makeTexture(descriptor: d)!, props = Props(catStyle: .ragdoll, keyboardStyle: .buttermilk)
    let still = CatMind(rig: CatRig.all[.ragdoll]!, seed: 1)
    var encoding = 0.0, drawing = 0.0
    for i in 0..<120 {
        still.step(1/30, .init())
        let start = Date(), buffer = renderer.encode(still, props, into: target)!
        buffer.commit()
        if i >= 20 { encoding -= start.timeIntervalSinceNow }
        buffer.waitUntilCompleted()
        if i >= 20 { drawing += buffer.gpuEndTime - buffer.gpuStartTime }
    }
    print(String(format: "      drawing: %.2f ms CPU, %.2f ms GPU a frame", encoding*10, drawing*10))
    exit(failures == 0 ? 0 : 1)
}
