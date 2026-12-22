import AppKit
import Metal

// Plays scripted scenes through the real CatMind and CatRenderer without a window.
//
//   tools/film.sh sheet OUT.png [scene] [seconds]   every cat at one moment
//   tools/film.sh still OUT.png scene cat seconds   one large frame
//   tools/film.sh strip OUT.png scene cat [count]   one cat across a scene
//   tools/film.sh frames DIR scene cat [keyboard]   30 fps PNG frames
//   tools/film.sh check                             assertions and timings

let arguments = Array(CommandLine.arguments.dropFirst())
Art.folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let renderer = CatRenderer()!

struct Scene {
    var length: Double
    var senses: (Double, CatMind) -> CatMind.Senses
    var events: [(Double, (CatMind) -> Void)] = []
    var drag: (Double) -> Point = { _ in .zero }
}

func still(_ p: Point, idle: Double = 0) -> CatMind.Senses {
    var s = CatMind.Senses(); s.cursor = p; s.idle = idle; return s
}
func type(_ text: String, from start: Double, every gap: Double) -> [(Double, (CatMind) -> Void)] {
    text.enumerated().compactMap { i, character in
        let legend = character == " " ? "" : String(character).uppercased()
        guard let cap = KeyCap.board.first(where: { $0.legend == legend }) else { return nil }
        let jitter = Double((i*7)%5)*0.012
        return (start + Double(i)*gap + jitter, { mind in
            mind.strike(code: cap.code, label: character == " " ? "␣" : String(character),
                        at: Point(Float(cap.center.x), Float(cap.center.y)), cursor: Point(20, 60))
        })
    }
}
func arc(_ t: Double, _ center: Point, _ size: Point, _ rate: Double) -> Point {
    center + Point(Float(cos(t*rate)), Float(sin(t*rate)))*size
}

let scenes: [String: Scene] = [
    "rest": Scene(length: 4, senses: { _, _ in still(Point(128, 60)) }),
    "follow": Scene(length: 5.03, senses: { t, _ in still(arc(t, Point(130, 70), Point(230, 120), 1.25)) }),
    "left": Scene(length: 3, senses: { _, _ in still(Point(-300, 0)) }),
    "right": Scene(length: 3, senses: { _, _ in still(Point(520, 130)) }),
    "up": Scene(length: 3, senses: { _, _ in still(Point(140, -300)) }),
    "type": Scene(length: 4.2, senses: { _, _ in still(Point(20, 60)) }, events: type("sneakpaw is typing", from: 0.4, every: 0.17)),
    // Slow typing with a pointer parked far away, and no permission to see the keys.
    "rhythm": Scene(length: 4, senses: { _, _ in still(Point(-300, -200)) },
                    events: (0..<6).map { i in (0.5 + Double(i)*0.6, { $0.strikeUnknown(cursor: Point(-300, -200)) }) }),
    "pet": Scene(length: 6, senses: { t, mind in
        let head = mind.rig.middle
        guard t > 0.5 else { return still(head + Point(70, -60)) }
        var s = still(head + Point(Float(sin(t*3.4))*26, -22 + Float(cos(t*3.4))*9)); s.overCat = true; return s
    }),
    "sleep": Scene(length: 9, senses: { t, _ in t > 7.2 ? still(Point(300, 40)) : still(Point(250, 100), idle: 140) }),
    "hunt": Scene(length: 5, senses: { t, _ in
        still(Point(128 + Float(sin(t*8.5))*66 + Float(sin(t*15))*8, 148 + Float(cos(t*9.7))*18))
    }),
    "startle": Scene(length: 2.4, senses: { _, _ in still(Point(200, 100)) }, events: [(0.6, { $0.bang() })]),
    "hello": Scene(length: 3, senses: { _, _ in still(Point(20, 60)) }, events: [(0.3, { $0.hear() })]),
    "lift": Scene(length: 4.6, senses: { t, _ in
        var s = still(Point(126, 60)); s.overCat = true; s.pressed = t > 0.5 && t < 3.3; s.dragging = s.pressed; return s
    }, drag: { t in t > 0.5 && t < 2.5 ? Point(Float(cos((t - 0.5)*6.2))*9, Float(sin((t - 0.5)*5))*2) : .zero }),
]

let background = MTLClearColor(red: 0.875, green: 0.914, blue: 0.886, alpha: 1)
func snapshot(_ mind: CatMind, _ cat: CatStyle, _ keys: KeyboardStyle, scale: CGFloat) -> CGImage {
    let w = Int(CGFloat(CatRenderer.canvas.z)*scale), h = Int(CGFloat(CatRenderer.canvas.w)*scale)
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
    d.usage = [.renderTarget, .shaderRead]; d.storageMode = .shared
    let target = renderer.device.makeTexture(descriptor: d)!
    let buffer = renderer.encode(mind, Props(catStyle: cat, keyboardStyle: keys), into: target, background: background)!
    buffer.commit(); buffer.waitUntilCompleted()
    let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w*4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    target.getBytes(context.data!, bytesPerRow: w*4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
    return context.makeImage()!
}
func save(_ image: CGImage, _ path: String) {
    let out = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(out, image, nil); CGImageDestinationFinalize(out)
}
/// Run a scene, visiting the mind once per requested moment.
func play(_ scene: Scene, _ cat: CatStyle, rate: Double = 120, visit: (Double, CatMind) -> Void) {
    let mind = CatMind(rig: CatRig.all[cat]!, seed: 7)
    var pending = scene.events[...]
    for i in 0..<Int(scene.length*rate) {
        let t = Double(i)/rate
        while let next = pending.first, next.0 <= t { next.1(mind); pending.removeFirst() }
        mind.step(1/rate, scene.senses(t, mind), drag: scene.drag(t)*Float(120/rate))
        visit(t, mind)
    }
}
func grid(_ images: [CGImage], columns: Int) -> CGImage {
    let w = images[0].width, h = images[0].height, rows = (images.count + columns - 1)/columns
    let c = CGContext(data: nil, width: w*columns, height: h*rows, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    for (i, image) in images.enumerated() { c.draw(image, in: CGRect(x: i%columns*w, y: (rows - 1 - i/columns)*h, width: w, height: h)) }
    return c.makeImage()!
}
func cat(_ name: String) -> CatStyle { CatStyle(rawValue: name == "bombay" ? "midnight" : name)! }

switch arguments.first {
case "sheet":
    let scene = scenes[arguments.count > 2 ? arguments[2] : "rest"]!
    let moment = arguments.count > 3 ? Double(arguments[3])! : scene.length - 0.1
    save(grid(CatStyle.allCases.map { style in
        var image: CGImage?
        play(scene, style) { t, mind in if image == nil && t >= moment { image = snapshot(mind, style, .buttermilk, scale: 1.2) } }
        return image!
    }, columns: 5), arguments[1])
case "still":
    let scene = scenes[arguments[2]]!, moment = Double(arguments[4])!
    var done = false
    play(scene, cat(arguments[3])) { t, mind in
        if !done && t >= moment { done = true; save(snapshot(mind, cat(arguments[3]), .buttermilk, scale: 4), arguments[1]) }
    }
case "strip":
    let scene = scenes[arguments[2]]!, style = cat(arguments[3]), count = arguments.count > 4 ? Int(arguments[4])! : 10
    var images: [CGImage] = []
    play(scene, style) { t, mind in
        if t >= (Double(images.count) + 0.5)*scene.length/Double(count) { images.append(snapshot(mind, style, .buttermilk, scale: 1.2)) }
    }
    save(grid(images, columns: 5), arguments[1])
case "frames":
    let scene = scenes[arguments[2]]!, style = cat(arguments[3])
    let keys = KeyboardStyle(rawValue: arguments.count > 4 ? arguments[4] : "buttermilk")!
    var n = 0
    play(scene, style) { t, mind in
        if t*30 >= Double(n) { save(snapshot(mind, style, keys, scale: 1.8), arguments[1] + String(format: "/%04d.png", n)); n += 1 }
    }
case "check":
    check()
default:
    print("usage: tools/film.sh sheet|strip|frames|check …")
}
