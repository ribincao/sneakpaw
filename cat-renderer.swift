import AppKit
import Metal
import simd

/// Mirrors `Pose` in cat-shaders.swift. Every field is a float4 on both sides.
private struct PoseBlock {
    var canvas = SIMD4<Float>(), rect = SIMD4<Float>()
    var eyes = (SIMD4<Float>(), SIMD4<Float>())
    var lids = SIMD4<Float>(), skull = SIMD4<Float>(), turn = SIMD4<Float>(), neck = SIMD4<Float>()
    var ears = (SIMD4<Float>(), SIMD4<Float>())
    var earPose = SIMD4<Float>(), chest = SIMD4<Float>(), gaze = SIMD4<Float>(), air = SIMD4<Float>()
    var seam = SIMD4<Float>(), lift = SIMD4<Float>(), mood = SIMD4<Float>()
    var spine = (SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>(),
                 SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>(),
                 SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>())
}

private struct Sprite {
    var frame, look, tint: SIMD4<Float>
    init(_ center: Point, _ half: Point, spin: Float = 0, opacity: Float = 1, kind: Float = 0, value: Float = 0, tint: SIMD4<Float> = .one) {
        frame = SIMD4(lowHalf: center, highHalf: half)
        look = SIMD4(spin, opacity, kind, value)
        self.tint = tint
    }
}

final class CatRenderer {
    /// The visible part of the drawing space. Hearts, tails and swings need headroom.
    static let canvas = SIMD4<Float>(-32, -52, 332, 280)

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let bodyPipe, tailPipe, liftPipe, spritePipe, limbPipe, groupPipe: MTLRenderPipelineState
    private var art: [String: MTLTexture] = [:]
    private var groups: [MTLTexture] = []
    private var keyboardKey = "", keyboardTexture: MTLTexture?
    private var mouseKey = "", mouseTexture: MTLTexture?
    private var heldKey = "", heldTexture: MTLTexture?
    private var glyphs: [String: MTLTexture] = [:]

    init?(device: MTLDevice? = MTLCreateSystemDefaultDevice()) {
        guard let device, let queue = device.makeCommandQueue() else { return nil }
        self.device = device
        self.queue = queue
        do {
            let library = try device.makeLibrary(source: catShaders, options: nil)
            func pipe(_ vertex: String, _ fragment: String) throws -> MTLRenderPipelineState {
                let d = MTLRenderPipelineDescriptor()
                d.vertexFunction = library.makeFunction(name: vertex)
                d.fragmentFunction = library.makeFunction(name: fragment)
                let c = d.colorAttachments[0]!
                c.pixelFormat = .bgra8Unorm
                c.isBlendingEnabled = true // premultiplied, in display space like Core Graphics
                c.sourceRGBBlendFactor = .one
                c.sourceAlphaBlendFactor = .one
                c.destinationRGBBlendFactor = .oneMinusSourceAlpha
                c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
                return try device.makeRenderPipelineState(descriptor: d)
            }
            bodyPipe = try pipe("bodyVertex", "bodyFragment")
            tailPipe = try pipe("tailVertex", "tailFragment")
            liftPipe = try pipe("liftVertex", "liftFragment")
            spritePipe = try pipe("spriteVertex", "spriteFragment")
            limbPipe = try pipe("limbVertex", "limbFragment")
            groupPipe = try pipe("spriteVertex", "groupFragment")
        } catch {
            NSLog("Sneakpaw could not build its renderer: \(error)")
            return nil
        }
    }

    // MARK: Textures

    /// Paint with a top-left origin, in units of `size`, into a mipmapped texture.
    private func texture(_ size: CGSize, scale: CGFloat, _ paint: () -> Void) -> MTLTexture {
        let w = Int((size.width*scale).rounded(.up)), h = Int((size.height*scale).rounded(.up))
        let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w*4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        context.interpolationQuality = .high
        context.translateBy(x: 0, y: CGFloat(h))
        context.scaleBy(x: scale, y: -scale)
        let old = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        paint()
        NSGraphicsContext.current = old
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: true)
        let texture = device.makeTexture(descriptor: d)!
        texture.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: context.data!, bytesPerRow: w*4)
        let buffer = queue.makeCommandBuffer()!, blit = buffer.makeBlitCommandEncoder()!
        blit.generateMipmaps(for: texture)
        blit.endEncoding()
        buffer.commit()
        return texture
    }

    private func draw(_ image: CGImage, in rect: CGRect) {
        let c = NSGraphicsContext.current!.cgContext
        c.saveGState()
        c.translateBy(x: rect.minX, y: rect.maxY)
        c.scaleBy(x: 1, y: -1)
        c.draw(image, in: CGRect(origin: .zero, size: rect.size))
        c.restoreGState()
    }

    private func painting(_ style: CatStyle, _ variant: String) -> MTLTexture {
        let key = style.rawValue + variant
        if let ready = art[key] { return ready }
        let image = Art.image(style, variant)
        let size = CGSize(width: image.width, height: image.height)
        let made = texture(size, scale: 1) { draw(image, in: CGRect(origin: .zero, size: size)) }
        art[key] = made
        return made
    }

    /// Bake the keyboard and mouse into the pickup art so they bend with the arms.
    private func held(_ props: Props) -> MTLTexture {
        let key = props.catStyle.rawValue + props.keyboardStyle.rawValue
        if key != heldKey || heldTexture == nil {
            heldKey = key
            let image = Art.image(props.catStyle, "-lift")
            heldTexture = texture(CGSize(width: 212, height: 212), scale: 768/212) {
                draw(image, in: CGRect(x: 0, y: 0, width: 212, height: 212))
                NSGraphicsContext.current!.cgContext.translateBy(x: 106, y: 32)
                props.drawHeldMouse()
                props.drawHeldKeyboard()
            }
        }
        return heldTexture!
    }

    private func keyboard(_ props: Props, _ pressed: Set<UInt16>) -> MTLTexture {
        let key = props.keyboardStyle.rawValue + pressed.sorted().map { "·\($0)" }.joined()
        if key != keyboardKey || keyboardTexture == nil {
            keyboardKey = key
            keyboardTexture = texture(CGSize(width: 197, height: 52), scale: 4) {
                NSGraphicsContext.current!.cgContext.translateBy(x: -50, y: -166)
                props.drawKeyboard(pressed: pressed)
            }
        }
        return keyboardTexture!
    }

    private func mouse(_ props: Props, _ mind: CatMind) -> MTLTexture {
        let step = Int((mind.wheel*10).rounded())
        let key = "\(props.keyboardStyle.rawValue)\(mind.mousePressed)\(step)"
        if key != mouseKey || mouseTexture == nil {
            mouseKey = key
            mouseTexture = texture(CGSize(width: 24, height: 32), scale: 8) {
                props.drawMouse(at: CGPoint(x: 12, y: 15), pressed: mind.mousePressed, wheel: Float(step)/10)
            }
        }
        return mouseTexture!
    }

    private func glyph(_ props: Props, _ text: String) -> MTLTexture {
        let key = props.keyboardStyle.rawValue + text
        if let ready = glyphs[key] { return ready }
        if glyphs.count > 160 { glyphs.removeAll() }
        let made = texture(CGSize(width: 20, height: 18), scale: 8) {
            props.box(CGRect(x: 1, y: 1, width: 18, height: 16), 4, props.keyboard.cap)
            props.label(text, CGPoint(x: 10, y: 9), 10, props.keyboard.legend)
        }
        glyphs[key] = made
        return made
    }

    private func symbol(_ kind: Particle.Kind) -> MTLTexture? {
        let key = "\(kind)"
        if let ready = glyphs[key] { return ready }
        let made = texture(CGSize(width: 20, height: 20), scale: 8) {
            switch kind {
            case .heart:
                let p = NSBezierPath()
                p.move(to: CGPoint(x: 10, y: 17.5))
                p.curve(to: CGPoint(x: 10, y: 6), controlPoint1: CGPoint(x: -4, y: 7.5), controlPoint2: CGPoint(x: 5, y: -2))
                p.curve(to: CGPoint(x: 10, y: 17.5), controlPoint1: CGPoint(x: 15, y: -2), controlPoint2: CGPoint(x: 24, y: 7.5))
                NSColor(srgbRed: 1, green: 0.42, blue: 0.52, alpha: 1).setFill(); p.fill()
                NSColor.white.withAlphaComponent(0.55).setFill()
                NSBezierPath(ovalIn: CGRect(x: 4.6, y: 4.8, width: 3.4, height: 2.6)).fill()
            case .snooze:
                let base = NSFont.systemFont(ofSize: 16, weight: .heavy)
                let font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 16) } ?? base
                let text = "z" as NSString, size = text.size(withAttributes: [.font: font])
                let at = CGPoint(x: 10 - size.width/2, y: 10 - size.height/2 - 1)
                // Readable over light and dark windows alike.
                text.draw(at: at, withAttributes: [.font: font, .strokeWidth: 26, .strokeColor: NSColor(srgbRed: 0.22, green: 0.27, blue: 0.40, alpha: 0.85)])
                text.draw(at: at, withAttributes: [.font: font, .foregroundColor: NSColor(srgbRed: 0.88, green: 0.93, blue: 1, alpha: 1)])
            case .spark:
                NSColor(srgbRed: 1, green: 0.86, blue: 0.42, alpha: 1).setFill()
                let p = NSBezierPath()
                for i in 0..<8 {
                    let r: CGFloat = i%2 == 0 ? 9.5 : 3, a = CGFloat(i)*CGFloat.pi/4
                    let q = CGPoint(x: 10 + r*cos(a), y: 10 + r*sin(a))
                    if i == 0 { p.move(to: q) } else { p.line(to: q) }
                }
                p.fill()
            }
        }
        glyphs[key] = made
        return made
    }

    // MARK: Drawing

    private func block(_ mind: CatMind) -> PoseBlock {
        let rig = mind.rig, pose = mind.pose
        var b = PoseBlock()
        b.canvas = Self.canvas
        b.rect = CatRig.frame
        b.eyes = (SIMD4(lowHalf: rig.eyes[0].center, highHalf: rig.eyes[0].radii), SIMD4(lowHalf: rig.eyes[1].center, highHalf: rig.eyes[1].radii))
        b.lids = SIMD4(rig.eyes[0].tilt, rig.eyes[1].tilt, pose.lids[0], pose.lids[1])
        b.skull = SIMD4(rig.middle.x, rig.middle.y + 5, rig.spread*1.42, rig.spread*1.28)
        b.turn = SIMD4(pose.yaw, pose.pitch, pose.roll, rig.nose.y)
        b.neck = SIMD4(pose.head.x, pose.head.y, rig.chin, rig.chin + 8)
        b.ears = (rig.ears[0], rig.ears[1])
        b.earPose = SIMD4(pose.ears[0], pose.folds[0], pose.ears[1], pose.folds[1])
        b.chest = SIMD4(pose.chest.x, pose.chest.y, pose.breath, rig.middle.x)
        b.gaze = SIMD4(pose.gaze.x, pose.gaze.y, pose.pupil, 0.60 + 0.10*pose.pupil)
        b.air = SIMD4(Float(mind.now.truncatingRemainder(dividingBy: 600)), rig.fluff, pose.wind, pose.squint)
        b.seam = SIMD4(rig.seamTop, rig.seamStep, rig.contact, pose.puff)
        b.lift = SIMD4(pose.sway, pose.lag, pose.kicks[0], pose.kicks[1])
        b.mood = SIMD4(pose.liftTail, 0, 0, 1)
        withUnsafeMutableBytes(of: &b.spine) { raw in
            let spine = raw.bindMemory(to: SIMD4<Float>.self)
            var at = rig.spine[0]
            for i in 0..<9 {
                if i > 0 {
                    let d = rig.spine[i] - rig.spine[i - 1], a = pose.tail[i - 1]
                    at += Point(d.x*cos(a) - d.y*sin(a), d.x*sin(a) + d.y*cos(a))
                }
                spine[i] = SIMD4(lowHalf: rig.spine[i], highHalf: at)
                spine[9 + i] = SIMD4(pose.tail[i], 0, 0, 0)
            }
        }
        return b
    }

    /// A foreleg is one ribbon along a curve from the shoulder to the toes.
    private func limb(_ mind: CatMind, _ side: Int) -> [SIMD4<Float>] {
        let pose = mind.pose, out: Float = side == 0 ? -1 : 1
        let free = mind.pawAngles[side]
        let headed = 1 - free
        let hop = side == 0 ? pose.mouseHop : pose.deckHop
        let shoulder = mind.rig.shoulders[side] + pose.chest + Point(0, -pose.breath)
        let toe = mind.paws[side] + Point(0, 3 - hop*headed)
        let d = toe - shoulder, length = max(1, simd_length(d))
        // At rest the paw stands upright. In the air it points along the reach.
        let ahead = simd_normalize(simd_mix(Point(0, 1), d/length, Point(repeating: free)) + Point(0, 0.001))
        let p1 = shoulder + simd_mix(Point(out*7, max(12, d.y*0.4)), Point(out*11, -3), Point(repeating: free))
        let p2 = toe - ahead*(15 + 0.12*length)
        func curve(_ t: Float) -> Point {
            let u = 1 - t
            return u*u*u*shoulder + 3*u*u*t*p1 + 3*u*t*t*p2 + t*t*t*toe
        }
        let count = 28
        let points = (0...count).map { curve(Float($0)/Float(count)) }
        var lengths: [Float] = [0]
        for i in 1...count { lengths.append(lengths[i - 1] + simd_distance(points[i], points[i - 1])) }
        let total = lengths[count], paw = min(15, total*0.34)
        let width = 14 + min(3, abs(d.x)*0.04) - free*3
        var strip: [SIMD4<Float>] = []
        for i in 0...count {
            let a = points[max(0, i - 1)], c = points[min(count, i + 1)]
            let along = simd_normalize(c - a + Point(0, 1e-4))
            let normal = Point(along.y, -along.x)
            // Keep the painted paw its natural size however far the arm reaches.
            let left = total - lengths[i]
            let v = left < paw ? 1 - 0.24*left/paw : 0.76*lengths[i]/(total - paw)
            for edge: Float in [-1, 1] {
                strip.append(SIMD4(lowHalf: points[i] + normal*edge*width, highHalf: Point(0.5 + edge*0.5*(side == 0 ? 1 : -1), v)))
            }
        }
        return strip
    }

    private func sprites(_ e: MTLRenderCommandEncoder, _ list: [Sprite], _ texture: MTLTexture?) {
        guard !list.isEmpty else { return }
        e.setRenderPipelineState(spritePipe)
        e.setVertexBytes(list, length: MemoryLayout<Sprite>.stride*list.count, index: 1)
        e.setFragmentTexture(texture, index: 0)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: list.count)
    }

    private func mesh(_ e: MTLRenderCommandEncoder, _ pipe: MTLRenderPipelineState, _ grid: Fleece, _ texture: MTLTexture, cells: Int) {
        e.setRenderPipelineState(pipe)
        // 441 nodes exceed the 4 KB inline limit.
        let buffer = device.makeBuffer(bytes: grid.nodes, length: MemoryLayout<SIMD4<Float>>.stride*grid.nodes.count, options: .storageModeShared)
        e.setVertexBuffer(buffer, offset: 0, index: 1)
        e.setFragmentTexture(texture, index: 0)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: cells*cells*6)
    }

    private func seated(_ e: MTLRenderCommandEncoder, _ mind: CatMind, _ props: Props) {
        let rig = mind.rig, pose = mind.pose, body = painting(props.catStyle, "")
        e.setFragmentBytes(rig.seam, length: rig.seam.count*4, index: 1)
        sprites(e, [Sprite(Point(rig.middle.x + 14, 190), Point(100, 11), opacity: 0.15, kind: 1)], body)
        mesh(e, tailPipe, mind.seated, body, cells: 48)
        mesh(e, bodyPipe, mind.seated, body, cells: 72)

        let deck = CatMind.deckScale
        let center = CatMind.deckCenter - Point(0, pose.deckHop)
        let half = Point(98.5, 26)*deck
        let hidden = max(0, 1 - pose.deckHop/14)
        sprites(e, [Sprite(center + Point(0, 9 + pose.deckHop), half + Point(9, 5), opacity: 0.24*hidden, kind: 1),
                    Sprite(mind.mouse + Point(0, 9), Point(16, 11), opacity: 0.30, kind: 1)], body)
        var pressed = Set(mind.strokes.filter { mind.now - $0.time < 0.09 }.map(\.code))
        if let key = mind.kneading { pressed.insert(key) }
        sprites(e, [Sprite(center, half)], keyboard(props, pressed))
        let accent = props.keyboard.accent.usingColorSpace(.sRGB)!
        let glow = SIMD4(Float(accent.redComponent), Float(accent.greenComponent), Float(accent.blueComponent), 1)
        // Clip the ripple to the keyboard so it reads as light under the caps.
        let deckRect = CGRect(x: CGFloat(center.x - half.x), y: CGFloat(center.y - half.y), width: CGFloat(half.x*2), height: CGFloat(half.y*2))
        clip(e, deckRect)
        sprites(e, mind.strokes.map {
            Sprite(CatMind.deckPoint($0.point) - Point(0, pose.deckHop), Point(46, 34), opacity: 0.95, kind: 2,
                   value: min(1, Float(mind.now - $0.time)/0.6), tint: glow)
        }, body)
        clip(e, nil)
        sprites(e, [Sprite(mind.mouse + Point(0, 1 - pose.mouseHop), Point(12, 16))], mouse(props, mind))

        let leg = painting(props.catStyle, "-leg")
        for side in 0...1 {
            var strip = limb(mind, side)
            e.setRenderPipelineState(limbPipe)
            e.setFragmentTexture(leg, index: 0)
            var look = SIMD4<Float>(0, 0.24, 0, 0)
            e.setVertexBytes(strip, length: 16*strip.count, index: 1)
            for i in strip.indices { strip[i].y += 2.2; strip[i].x += 0.8 }
            var dim = SIMD4<Float>(0.20, 0, 0, 0)
            e.setVertexBytes(strip, length: 16*strip.count, index: 1)
            e.setFragmentBytes(&dim, length: 16, index: 0)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: strip.count)
            for i in strip.indices { strip[i].y -= 2.2; strip[i].x -= 0.8 }
            e.setVertexBytes(strip, length: 16*strip.count, index: 1)
            e.setFragmentBytes(&look, length: 16, index: 0)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: strip.count)
        }
    }

    private var viewport = CGSize.zero
    private func clip(_ e: MTLRenderCommandEncoder, _ rect: CGRect?) {
        let full = CGRect(origin: .zero, size: viewport)
        var pixels = full
        if let rect {
            let sx = viewport.width/CGFloat(Self.canvas.z), sy = viewport.height/CGFloat(Self.canvas.w)
            pixels = CGRect(x: (rect.minX - CGFloat(Self.canvas.x))*sx, y: (rect.minY - CGFloat(Self.canvas.y))*sy,
                            width: rect.width*sx, height: rect.height*sy).integral.intersection(full)
        }
        guard !pixels.isEmpty else { return }
        e.setScissorRect(MTLScissorRect(x: Int(pixels.minX), y: Int(pixels.minY), width: Int(pixels.width), height: Int(pixels.height)))
    }

    private func hanging(_ e: MTLRenderCommandEncoder, _ mind: CatMind, _ props: Props) {
        mesh(e, liftPipe, mind.hanging, held(props), cells: 72)
    }

    private func pass(_ buffer: MTLCommandBuffer, _ target: MTLTexture, _ block: PoseBlock, clear: MTLClearColor = MTLClearColor(), _ body: (MTLRenderCommandEncoder) -> Void) {
        let d = MTLRenderPassDescriptor()
        d.colorAttachments[0].texture = target
        d.colorAttachments[0].loadAction = .clear
        d.colorAttachments[0].storeAction = .store
        d.colorAttachments[0].clearColor = clear
        let e = buffer.makeRenderCommandEncoder(descriptor: d)!
        viewport = CGSize(width: target.width, height: target.height)
        var block = block
        e.setVertexBytes(&block, length: MemoryLayout<PoseBlock>.stride, index: 0)
        e.setFragmentBytes(&block, length: MemoryLayout<PoseBlock>.stride, index: 0)
        body(e)
        e.endEncoding()
    }

    func encode(_ mind: CatMind, _ props: Props, into target: MTLTexture, background: MTLClearColor = MTLClearColor()) -> MTLCommandBuffer? {
        guard let buffer = queue.makeCommandBuffer() else { return nil }
        let blend = smooth(0, 1, mind.pose.lift)
        let ground = block(mind)
        var air = ground
        air.rect = SIMD4(20, 2, 212, 212)
        air.chest = SIMD4(0, (1 - blend)*9, 0, 0)

        // Flatten each pose before the crossfade so overlapping parts never show through.
        let fading = blend > 0 && blend < 1
        if fading {
            if groups.first?.width != target.width || groups.first?.height != target.height {
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: target.width, height: target.height, mipmapped: false)
                d.usage = [.renderTarget, .shaderRead]
                d.storageMode = .private
                groups = (0..<2).compactMap { _ in device.makeTexture(descriptor: d) }
            }
            pass(buffer, groups[0], ground) { seated($0, mind, props) }
            pass(buffer, groups[1], air) { hanging($0, mind, props) }
        }
        pass(buffer, target, blend == 1 ? air : ground, clear: background) { e in
            if fading {
                let middle = Self.canvas.lowHalf + Self.canvas.highHalf/2, half = Self.canvas.highHalf/2
                e.setRenderPipelineState(groupPipe)
                for (i, alpha) in [1 - blend, blend].enumerated() {
                    // Being picked up stretches the seated cat; landing squashes it.
                    let stretch: Point = i == 0 ? Point(1 - 0.05*blend, 1 + 0.07*blend) : .one
                    var s = Sprite(middle - Point(0, i == 0 ? 12*blend : 0), half*stretch, opacity: alpha)
                    e.setVertexBytes(&s, length: MemoryLayout<Sprite>.stride, index: 1)
                    e.setFragmentTexture(groups[i], index: 0)
                    e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: 1)
                }
            } else if blend == 1 {
                hanging(e, mind, props)
            } else {
                seated(e, mind, props)
            }
            for s in mind.strokes where !s.label.isEmpty {
                let phase = min(1, Float(mind.now - s.time)/0.55)
                guard phase < 1, blend == 0 else { continue }
                let key = CatMind.deckPoint(s.point), pop = 0.7 + 0.3*smooth(0, 0.18, phase)
                sprites(e, [Sprite(Point(key.x, key.y - 12 - 29*phase), Point(10, 9)*pop, opacity: min(1, (1 - phase)*3))], glyph(props, s.label))
            }
            for p in mind.particles {
                let t = p.age/p.life
                let grow = smooth(0, 0.15, t)*(p.kind == .snooze ? 0.7 + 0.6*t : 1)
                sprites(e, [Sprite(p.at, Point(repeating: p.size*grow), spin: p.spin, opacity: min(1, (1 - t)*2.2))], symbol(p.kind))
            }
        }
        return buffer
    }
}
