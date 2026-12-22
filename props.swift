import AppKit

private func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
private func shade(_ rgb: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
}
enum CatStyle: String, CaseIterable {
    case ragdoll
    case bombay = "midnight" // Keep the existing black-cat preference.
    case golden, silver, orange, seal, lihua, exotic
    case devonRex, maineCoon, siamese, americanShorthair, sphynx
    var title: String {
        switch self {
        case .ragdoll: return "Ragdoll（布偶貓）"
        case .bombay: return "Bombay（孟買貓）"
        case .golden: return "Golden Shaded（金漸層）"
        case .silver: return "Silver Shaded（銀漸層）"
        case .orange: return "Orange Tabby（橘貓）"
        case .seal: return "Seal Bicolor Ragdoll（海豹雙色布偶貓）"
        case .lihua: return "Chinese Li Hua（狸花貓）"
        case .exotic: return "Exotic Shorthair（加菲貓）"
        case .devonRex: return "Devon Rex（德文卷毛貓）"
        case .maineCoon: return "Maine Coon（緬因貓）"
        case .siamese: return "Siamese（暹羅貓）"
        case .americanShorthair: return "American Shorthair（美國短毛貓）"
        case .sphynx: return "Sphynx（斯芬克斯貓）"
        }
    }
}
enum KeyboardStyle: String, CaseIterable {
    case buttermilk, graphite
    case sakura = "sakura milk"
    case matcha = "matcha ceramic"
    case glacier = "glacier glass"
    case retro = "retro terminal"
    case walnut = "walnut studio"
}
struct KeyboardSkin {
    let base, cap, edge, accent, legend: NSColor
    static let graphite = KeyboardSkin(base: shade(0x282c34), cap: shade(0x434955), edge: shade(0x1c2027),
        accent: shade(0x5e728e), legend: shade(0xf5f4ec))
    static let buttermilk = KeyboardSkin(base: shade(0x343332), cap: shade(0xfff4dc), edge: shade(0xc7b89e),
        accent: shade(0xffbd51), legend: shade(0x685f52))
    static let finishes: [KeyboardStyle:KeyboardSkin] = {
        func finish(_ base: Int, _ cap: Int, _ edge: Int, _ accent: Int, _ legend: Int) -> KeyboardSkin {
            KeyboardSkin(base: shade(base), cap: shade(cap), edge: shade(edge), accent: shade(accent), legend: shade(legend))
        }
        return [.buttermilk:.buttermilk, .graphite:.graphite,
                .sakura:finish(0xB56C86,0xFFE8E9,0xC892A4,0xF49EAD,0x6C3449),
                .matcha:finish(0x566B4A,0xE6ECD3,0xA6B494,0xADC781,0x384633),
                .glacier:finish(0x69B5D2,0xD9F7FF,0x8DC9DD,0xA9C3FA,0x24516B),
                .retro:finish(0x202B27,0x35473B,0x15241D,0x48724A,0xB7F9A3),
                .walnut:finish(0x795138,0xF1D9AD,0xAB835D,0xD19558,0x543827)]
    }()

}

struct KeyCap {
    let code: UInt16
    let legend: String
    let rect: CGRect
    var center: CGPoint { pt(rect.midX, rect.midY) }
    static let board: [KeyCap] = {
        let rows: [([UInt16], [String])] = [
            ([18,19,20,21,23,22,26,28,25,29,27,24], Array("1234567890-=").map(String.init)),
            ([12,13,14,15,17,16,32,34,31,35,33,30], Array("QWERTYUIOP[]").map(String.init)),
            ([0,1,2,3,5,4,38,40,37,41,39,36], Array("ASDFGHJKL;'↵").map(String.init)),
            ([6,7,8,9,11,45,46,43,47,44], Array("ZXCVBNM,./").map(String.init))]
        var caps: [KeyCap] = []
        for (r,row) in rows.enumerated() {
            for (i,code) in row.0.enumerated() {
                caps.append(KeyCap(code: code, legend: row.1[i], rect: CGRect(x: 55 + Double(i)*15.2 + Double(r)*2, y: 170 + 9*Double(r), width: 13.8, height: 7.9)))
            }
        }
        caps.append(KeyCap(code: 49, legend: "", rect: CGRect(x: 102,y: 206,width: 95,height: 7)))
        // Rotate the physical layout around the deck center. The cat faces the viewer.
        return caps.map { key in
            let r = key.rect
            return KeyCap(code: key.code, legend: key.legend,
                          rect: CGRect(x: 297-r.maxX, y: 384-r.maxY, width: r.width, height: r.height))
        }
    }()
}
/// Draws the desk toys with Core Graphics. The renderer keeps the results as textures.
struct Props {
    let catStyle: CatStyle
    let keyboardStyle: KeyboardStyle
    var keyboard: KeyboardSkin { KeyboardSkin.finishes[keyboardStyle]! }

    func box(_ rect: CGRect,_ r: CGFloat,_ color: NSColor) {
        color.setFill(); NSBezierPath(roundedRect:rect,xRadius:r,yRadius:r).fill()
    }
    func label(_ s: String,_ p: CGPoint,_ size: CGFloat,_ color: NSColor) {
        let attrs: [NSAttributedString.Key:Any] = [.font:NSFont.monospacedSystemFont(ofSize:size,weight:.semibold),.foregroundColor:color]
        let str = s as NSString, m = str.size(withAttributes:attrs)
        str.draw(at:pt(p.x-m.width/2,p.y-m.height/2),withAttributes:attrs)
    }
    // Landmarks in each pickup illustration, measured on a 460 × 460 canvas.
    private struct Grip {
        let top, outer, bottom: CGPoint
        let paw: [CGPoint]
    }
    private static let grips: [CatStyle:Grip] = [
        .devonRex: Grip(top: pt(278,157), outer: pt(315,165), bottom: pt(232,308), paw: [pt(300,207), pt(289,216), pt(281,221), pt(273,232), pt(270,243), pt(273,251), pt(281,256), pt(290,255)]),
        .maineCoon: Grip(top: pt(269,155), outer: pt(308,165), bottom: pt(215,307), paw: [pt(288,207), pt(278,217), pt(267,221), pt(258,230), pt(255,243), pt(260,254), pt(268,259), pt(279,257)]),
        .siamese: Grip(top: pt(265,156), outer: pt(304,164), bottom: pt(213,308), paw: [pt(289,207), pt(276,218), pt(268,221), pt(260,231), pt(254,243), pt(260,253), pt(270,257), pt(278,255)]),
        .americanShorthair: Grip(top: pt(274,155), outer: pt(315,165), bottom: pt(221,304), paw: [pt(295,208), pt(285,217), pt(275,221), pt(267,231), pt(263,243), pt(270,253), pt(278,257), pt(287,255)]),
        .sphynx: Grip(top: pt(263,157), outer: pt(301,165), bottom: pt(209,305), paw: [pt(280,208), pt(272,218), pt(262,221), pt(254,231), pt(250,244), pt(255,253), pt(264,257), pt(273,255)]),
        .ragdoll: Grip(top: pt(294,151), outer: pt(329,161), bottom: pt(242,300), paw: [pt(312,210), pt(307,212), pt(299,216), pt(291,222), pt(285,229), pt(283,235), pt(284,243), pt(289,250), pt(297,253), pt(302,252)]),
        .exotic: Grip(top: pt(270,156), outer: pt(306,165), bottom: pt(217,301), paw: [pt(284,219), pt(279,220), pt(270,226), pt(261,234), pt(258,241), pt(258,249), pt(262,255), pt(270,259), pt(277,259)]),
        .golden: Grip(top: pt(271,156), outer: pt(307,165), bottom: pt(220,300), paw: [pt(288,216), pt(282,218), pt(271,225), pt(263,233), pt(260,241), pt(262,249), pt(268,254), pt(276,256), pt(281,254)]),
        .lihua: Grip(top: pt(271,164), outer: pt(306,174), bottom: pt(223,309), paw: [pt(286,226), pt(279,228), pt(269,234), pt(262,242), pt(259,249), pt(260,256), pt(266,263), pt(273,266), pt(280,266)]),
        .bombay: Grip(top: pt(292,150), outer: pt(329,161), bottom: pt(238,300), paw: [pt(313,207), pt(306,211), pt(295,217), pt(286,226), pt(282,233), pt(282,241), pt(286,248), pt(293,252), pt(301,253)]),
        .orange: Grip(top: pt(269,157), outer: pt(304,166), bottom: pt(218,299), paw: [pt(285,215), pt(276,218), pt(268,224), pt(260,233), pt(258,241), pt(261,248), pt(268,254), pt(275,255)]),
        .seal: Grip(top: pt(271,158), outer: pt(305,168), bottom: pt(219,301), paw: [pt(288,216), pt(280,220), pt(271,227), pt(263,234), pt(260,242), pt(261,249), pt(267,254), pt(274,257), pt(279,256)]),
        .silver: Grip(top: pt(273,157), outer: pt(309,167), bottom: pt(222,302), paw: [pt(289,217), pt(282,220), pt(273,226), pt(265,234), pt(262,243), pt(264,250), pt(270,256), pt(277,258), pt(282,256)])
    ]

    func drawHeldKeyboard() {
        guard let grip = Self.grips[catStyle] else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let sprite = NSAffineTransform()
        sprite.translateX(by: -106, yBy: -32)
        sprite.scale(by: 212/460)
        sprite.concat()
        let width = pt(grip.outer.x-grip.top.x, grip.outer.y-grip.top.y)
        let length = pt(grip.bottom.x-grip.top.x, grip.bottom.y-grip.top.y)
        let visible = NSBezierPath()
        visible.move(to: grip.top)
        visible.line(to: grip.outer)
        for point in grip.paw { visible.line(to: point) }
        visible.line(to: pt(grip.bottom.x+width.x, grip.bottom.y+width.y))
        visible.line(to: grip.bottom)
        visible.close()
        visible.addClip()
        let deck = NSAffineTransform()
        deck.transformStruct = NSAffineTransformStruct(m11: -length.x/197, m12: -length.y/197,
            m21: width.x/52, m22: width.y/52, tX: grip.bottom.x, tY: grip.bottom.y)
        deck.concat()
        NSGraphicsContext.current!.cgContext.translateBy(x: -50, y: -166)
        drawKeyboard()
    }

    func drawMouse(at center: CGPoint, pressed: [Bool] = [false, false], wheel: Float = 0) {
        let shell = CGRect(x:center.x-10,y:center.y-13,width:20,height:27)
        box(shell.offsetBy(dx:0,dy:1.5),9,keyboard.edge)
        box(shell,9,keyboard.cap)
        box(CGRect(x:center.x-0.45,y:shell.maxY-10,width:0.9,height:10),0.45,keyboard.edge)
        // The mouse faces the cat, so its left button is on the viewer's right.
        for (button, down) in pressed.enumerated() where down {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect:CGRect(x:button == 0 ? center.x+0.45 : shell.minX,y:shell.maxY-11,width:9.55,height:11)).addClip()
            box(shell,9,keyboard.accent)
            NSGraphicsContext.restoreGraphicsState()
        }
        let wheelRect = CGRect(x:center.x-1.3,y:shell.maxY-9.5,width:2.6,height:5.5)
        box(wheelRect,1.3,keyboard.legend)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect:wheelRect,xRadius:1.3,yRadius:1.3).addClip()
        let phase = CGFloat(wheel-floor(wheel))*2
        for i in -1..<4 { box(CGRect(x:wheelRect.minX,y:wheelRect.minY+CGFloat(i)*2+phase,width:2.6,height:0.7),0,keyboard.cap.withAlphaComponent(0.55)) }
        NSGraphicsContext.restoreGraphicsState()
    }

    func drawHeldMouse() {
        // Trace the underside of each forearm in the 230-point pickup canvas.
        let edge: [CGPoint]
        let center: CGPoint
        switch catStyle {
        case .devonRex:
            edge = [pt(63.5,111), pt(63,119.5), pt(68.5,122.5), pt(79,120.5), pt(84,127), pt(93,129.5), pt(95,119.5)]
            center = pt(81,125.5)
        case .maineCoon:
            edge = [pt(45.5,111.5), pt(44.5,120.5), pt(53,126), pt(60.5,122.5), pt(68,127), pt(78,129), pt(80,118.5)]
            center = pt(62.5,127.5)
        case .siamese:
            edge = [pt(51,109), pt(51,117), pt(58,119.5), pt(68,119.5), pt(75,126.5), pt(82.5,127.5), pt(84.5,117)]
            center = pt(70,124.5)
        case .americanShorthair:
            edge = [pt(48,112), pt(49,122), pt(56.5,124.5), pt(65.5,121.5), pt(71.5,126), pt(81.5,129), pt(85,118.5)]
            center = pt(67.5,126.5)
        case .sphynx:
            edge = [pt(57.5,109.5), pt(56.5,117.5), pt(62,122), pt(72,120.5), pt(77,126), pt(88.5,129), pt(90.5,119)]
            center = pt(74,125.5)
        case .ragdoll:
            edge = [pt(57,109.75), pt(59.25,120.75), pt(70.5,118.5), pt(75.25,120), pt(79.5,124), pt(85.5,123.25), pt(87.75,118)]
            center = pt(75.75,123.75)
        case .exotic:
            edge = [pt(49.75,114.5), pt(51.5,125), pt(58.5,127.5), pt(69.75,125.75), pt(76,129.75), pt(83.5,129.25), pt(87.5,123.75)]
            center = pt(70.5,130)
        case .golden:
            edge = [pt(48.5,110.5), pt(49.75,120.75), pt(56.25,122.5), pt(64,120.75), pt(69,124.25), pt(76.25,125.25), pt(79,119.5)]
            center = pt(66,125.25)
        case .lihua:
            edge = [pt(50.25,115.5), pt(51.25,124.5), pt(57.5,127.75), pt(66.25,125.75), pt(72,130.25), pt(78.25,130.5), pt(81.5,125)]
            center = pt(67.75,130.25)
        case .bombay:
            edge = [pt(58.25,110.25), pt(59.5,118.5), pt(65.75,120.25), pt(74,119.75), pt(80,124.75), pt(86.25,125.25), pt(90.25,119.5)]
            center = pt(75.75,124)
        case .orange:
            edge = [pt(50.25,111), pt(51.25,118.75), pt(57.25,121), pt(64,119.5), pt(69.25,124.5), pt(76.75,124.25), pt(79,118.5)]
            center = pt(66.75,123.75)
        case .seal:
            edge = [pt(49.25,112.75), pt(50.75,121), pt(56,124), pt(65.25,122.25), pt(70.75,126), pt(77.25,126.5), pt(79.75,121)]
            center = pt(67.25,126.75)
        case .silver:
            edge = [pt(49.25,112.25), pt(50.5,120.75), pt(56.25,124), pt(66.25,121.75), pt(72,125.75), pt(78.5,126.5), pt(81.25,120.75)]
            center = pt(68,126.5)
        }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let sprite = NSAffineTransform()
        sprite.translateX(by:-106,yBy:-32)
        sprite.scale(by:212/230)
        sprite.concat()
        let visible = NSBezierPath()
        visible.move(to:edge[0])
        visible.curve(to:edge[3],controlPoint1:edge[1],controlPoint2:edge[2])
        visible.curve(to:edge[6],controlPoint1:edge[4],controlPoint2:edge[5])
        visible.line(to:pt(edge[6].x,center.y+24))
        visible.line(to:pt(edge[0].x,center.y+24))
        visible.close()
        visible.addClip()
        let tilt = NSAffineTransform()
        tilt.translateX(by:center.x,yBy:center.y)
        tilt.rotate(byDegrees:-16)
        tilt.concat()
        drawMouse(at:.zero)
    }

    func drawKeyboard(pressed: Set<UInt16> = []) {
        box(CGRect(x:50,y:166,width:197,height:52),6,keyboard.base)
        let radius: CGFloat
        switch keyboardStyle {
        case .sakura, .matcha: radius = 3.6
        case .glacier, .retro: radius = 1
        default: radius = 2
        }
        switch keyboardStyle {
        case .glacier:
            box(CGRect(x:52,y:167,width:193,height:1.5),1,.white.withAlphaComponent(0.8))
        case .retro:
            for i in 0..<3 { box(CGRect(x:57+CGFloat(i)*5,y:173,width:3,height:2),1,keyboard.legend) }
        case .walnut:
            for y in [168,175,211,215] { box(CGRect(x:54,y:y,width:189,height:1),0.5,keyboard.edge) }
        default: break
        }
        for c in KeyCap.board {
            let down = pressed.contains(c.code)
            let accent = c.code == 36 || (c.code == 49 && radius != 2) || (keyboardStyle == .sakura && c.code <= 2)
            box(c.rect.offsetBy(dx:0,dy:1.2),radius,keyboard.edge)
            box(c.rect.offsetBy(dx:0,dy:down ? 1 : 0),radius,(down || accent) ? keyboard.accent : keyboard.cap)
            NSGraphicsContext.saveGraphicsState()
            let orientation = NSAffineTransform()
            orientation.translateX(by: c.center.x, yBy: c.center.y)
            orientation.rotate(byDegrees: 180)
            orientation.concat()
            label(c.legend,.zero,5.8,keyboard.legend)
            NSGraphicsContext.restoreGraphicsState()
        }
    }
}
