import AppKit

/// Finds artwork in the app bundle, or in a plain folder for the film tool.
enum Art {
    static var folder: URL?
    static func url(_ path: String) -> URL {
        (folder ?? Bundle.main.resourceURL!).appendingPathComponent(path)
    }
    static func image(_ style: CatStyle, _ variant: String = "") -> CGImage {
        let name: String
        switch style {
        case .ragdoll: name = "ragdoll" + variant
        case .bombay where variant != "-lift": name = "bombay" + variant
        default: name = "Coats/" + style.rawValue + variant
        }
        let source = CGImageSourceCreateWithURL(url(name + ".png") as CFURL, nil)!
        return CGImageSourceCreateImageAtIndex(source, 0, nil)!
    }
}

/// Anatomy measured by tools/build-rig.py, converted to the 268 × 228 drawing space.
struct CatRig {
    struct Eye { let center, radii: SIMD2<Float>; let tilt: Float }
    static let frame = SIMD4<Float>(48, 6, 179, 186)
    let eyes: [Eye]
    let ears: [SIMD4<Float>]
    let nose: SIMD2<Float>
    let chin, fluff: Float
    let seam: [Float]
    let seamTop, seamStep, contact: Float
    let spine: [SIMD2<Float>]
    let shoulders: [SIMD2<Float>]
    var middle: SIMD2<Float> { (eyes[0].center + eyes[1].center)/2 }
    var spread: Float { eyes[1].center.x - eyes[0].center.x }

    private struct File: Decodable {
        struct Seam: Decodable { let top, step, contact: Float; let x: [Float] }
        let size: [Float], eyes: [[Float]], ears: [[Float]], nose: [Float]
        let chin, fluff: Float
        let seam: Seam
        let tail: [[Float]]
    }
    static let all: [CatStyle: CatRig] = {
        let files = try! JSONDecoder().decode([String: File].self, from: Data(contentsOf: Art.url("rig.json")))
        return Dictionary(uniqueKeysWithValues: CatStyle.allCases.map { ($0, CatRig(files[$0.rawValue]!, $0)) })
    }()

    private init(_ file: File, _ style: CatStyle) {
        let scale = SIMD2(Self.frame.z/file.size[0], Self.frame.w/file.size[1])
        let origin = SIMD2(Self.frame.x, Self.frame.y)
        func point(_ x: Float, _ y: Float) -> SIMD2<Float> { origin + SIMD2(x, y)*scale }
        eyes = file.eyes.map { Eye(center: point($0[0], $0[1]), radii: SIMD2($0[2], $0[3])*scale, tilt: $0[4]) }
        ears = file.ears.map { SIMD4(lowHalf: point($0[0], $0[1]), highHalf: point($0[2], $0[3])) }
        nose = point(file.nose[0], file.nose[1])
        chin = point(0, file.chin).y
        fluff = file.fluff
        seam = file.seam.x.map { point($0, 0).x }
        seamTop = point(0, file.seam.top).y
        seamStep = file.seam.step*scale.y
        contact = point(0, file.seam.contact).y
        spine = file.tail.map { point($0[0], $0[1]) }
        let center = (eyes[0].center.x + eyes[1].center.x)/2
        let height: Float = style == .bombay ? 109 : style == .ragdoll ? 112 : 111
        shoulders = [SIMD2(center - 24, height), SIMD2(center + 24, height)]
    }
}
