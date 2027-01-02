import Foundation
import Metal

// Runs the shaders of Shaders.metal through Metal's interface and compares what comes out with the same sums done here. Xcode compiles the
// shaders into default.metallib; where there is none, their text is in the package and is compiled when the app runs.
typealias V4 = SIMD4<Float>
struct Uniforms {
    var transform = (V4(1, 0, 0, 0), V4(0, 1, 0, 0), V4(0, 0, 1, 0), V4(0, 0, 0, 1))  // columns
    var tint = SIMD4<Float>(1, 1, 1, 1)
    var light: (Float, Float, Float) = (0, 0, 0)
    var scale: Float = 1
    var size = SIMD2<UInt32>(0, 0)
}
typealias Pixel = SIMD4<UInt8>

var failures = 0
func check(_ ok: Bool, _ what: @autoclosure () -> String) {
    if !ok { failures += 1; print("FAILED: \(what())") }
}
func near(_ got: [Float], _ want: [Float], _ what: String, by error: Float = 2e-3) {
    check(got.count == want.count, "\(what): \(got.count) values, not \(want.count)")
    for (k, (g, w)) in zip(got, want).enumerated() where !(abs(g - w) <= error * max(1, abs(w))) { check(false, "\(what)[\(k)]: \(g), not \(w)") }
}

final class Checks {
    let device: MTLDevice, queue: MTLCommandQueue, library: MTLLibrary
    init(_ device: MTLDevice) throws {
        self.device = device
        queue = device.makeCommandQueue()!
        if let compiled = device.makeDefaultLibrary() { library = compiled } else {
            library = try device.makeLibrary(source: String(contentsOf: Bundle.main.url(forResource: "Shaders", withExtension: "metal")!), options: nil)
        }
    }
    func buffer<T>(_ values: [T]) -> MTLBuffer { values.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)! } }
    func array<T>(_ buffer: MTLBuffer, _ type: T.Type = T.self) -> [T] {
        Array(UnsafeBufferPointer(start: buffer.contents().assumingMemoryBound(to: T.self), count: buffer.length / MemoryLayout<T>.stride))
    }
    func finish(_ commands: MTLCommandBuffer, _ what: String) {
        commands.commit()
        commands.waitUntilCompleted()
        check(commands.status == .completed && commands.error == nil, "\(what): \(String(describing: commands.error))")
    }
    /// Runs a kernel once per element; the first buffer is `input`, the second takes `count` results.
    func compute<In, Out>(_ name: String, _ input: [In], _ count: Int, group: Int = 0, constants: MTLFunctionConstantValues? = nil,
                          _ more: (MTLComputeCommandEncoder) -> Void = { _ in }) throws -> [Out] {
        let f = try constants.map { try library.makeFunction(name: name, constantValues: $0) } ?? library.makeFunction(name: name)!
        check(f.functionType == .kernel && f.name == name, "\(name): the function's name and kind")
        let state = try device.makeComputePipelineState(function: f)
        let out = device.makeBuffer(length: count * MemoryLayout<Out>.stride, options: .storageModeShared)!
        let commands = queue.makeCommandBuffer()!, encoder = commands.makeComputeCommandEncoder()!
        encoder.setComputePipelineState(state)
        encoder.setBuffer(buffer(input), offset: 0, index: 0)
        encoder.setBuffer(out, offset: 0, index: 1)
        more(encoder)
        encoder.dispatchThreads(MTLSize(width: input.count, height: 1, depth: 1),
                                threadsPerThreadgroup: MTLSize(width: group > 0 ? group : min(state.maxTotalThreadsPerThreadgroup, 16), height: 1, depth: 1))
        encoder.endEncoding()
        finish(commands, name)
        return array(out)
    }

    func kernels() throws {
        let xs: [Float] = [-2.5, -1, -0.25, 0, 0.5, 1, 1.75, 3]
        near(try compute("addFloats", xs, 8), xs.map { $0 * 2 + 1 }, "addFloats")

        var u = Uniforms()
        u.transform = (V4(1, 0, 3, 0), V4(2, 1, 0, 0), V4(0, 0, 1, 0), V4(1, 2, 0, 1))
        u.tint = SIMD4(0.5, 0.25, 2, 1); u.light = (1, 2, 3); u.scale = 0.5
        let vs = (0..<40).map { SIMD4<Float>(Float($0), 1, Float($0 % 7) - 3, 1) }
        let got: [SIMD4<Float>] = try compute("vectors", vs, 40) { $0.setBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 2) }
        near(got.flatMap { [$0.x, $0.y, $0.z, $0.w] }, vs.flatMap { v -> [Float] in
            let t = u.transform.0 * v.x + u.transform.1 * v.y + u.transform.2 * v.z + u.transform.3 * v.w
            return [t.z + 1.5, t.y + 1, t.x + 0.5, (v * u.tint).sum()]
        }, "vectors")

        near(try compute("mathFunctions", xs, 8 * 24), xs.flatMap { (x: Float) -> [Float] in
            let a: [Float] = [sinf(x), cosf(x), tanf(x), expf(x), logf(x + 4), abs(x).squareRoot(), powf(abs(x), 1.5), floorf(x), ceilf(x), x - floorf(x), roundf(x), truncf(x)]
            let t = min(max((x + 2) / 4, 0), 1)
            return a + [min(x, 0.5), max(x, 0.5), min(max(x, -1), 1), 1 + 2 * x, x < 0 ? 0 : 1, t * t * (3 - 2 * t), x > 0 ? 1 : x < 0 ? -1 : 0, fmodf(x, 0.75),
                        atan2f(x, 2), min(max(x, 0), 1), 1 / (abs(x) + 1).squareRoot(), exp2f(x)]
        }, "mathFunctions")

        let ds = [SIMD4<Float>(1, 2, 3, 0), SIMD4(-1, 5, 0.5, 0)], b = SIMD3<Float>(0, 1, 2)
        let g: [SIMD4<Float>] = try compute("geometry", ds, 8)
        near(g.flatMap { [$0.x, $0.y, $0.z, $0.w] }, ds.flatMap { v -> [Float] in
            func dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { (a * b).sum() }
            let a = SIMD3(v.x, v.y, v.z), c = SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
            let n = a / dot(a, a).squareRoot(), r = a - b * (2 * dot(a, b) / dot(b, b))
            let more = [a.x > b.x, a.y > b.y, a.z > b.z]
            return [c.x, c.y, c.z, dot(a, b), n.x, n.y, n.z, dot(a, a).squareRoot(), r.x, r.y, r.z, dot(a - b, a - b).squareRoot(),
                    more.contains(true) ? 1 : 0, more.contains(false) ? 0 : 1, a.x < b.y ? b.y : a.x, 5]
        }, "geometry")

        let ints: [Int32] = [0, 1, -1, 7, -7, 1234567, -1234567, .max, .min + 1]
        let whole: [Int32] = try compute("integers", ints, ints.count * 12)
        let want = ints.flatMap { x -> [Int32] in
            [x / 3, x % 3, x >> 2, Int32(bitPattern: UInt32(bitPattern: x) >> 2), x &<< 3, x & 0xff, x ^ 0x55, Int32(x.nonzeroBitCount), abs(x),
             Int32(x.leadingZeroBitCount), min(max(x, -5), 5), Int32(Int16(truncatingIfNeeded: x)) + Int32(UInt8(truncatingIfNeeded: x))]
        }
        check(whole == want, "integers: \(whole), not \(want)")

        // Half numbers as bits, since an Intel Mac has no type for them: 1, 0.5, 2, 0.5 gives 0.75, 0.5, 1.25, 2.
        let half: [SIMD4<UInt16>] = try compute("halves", [SIMD4<UInt16>(0x3C00, 0x3800, 0x4000, 0x3800)], 1)
        check(half == [SIMD4(0x3A00, 0x3800, 0x3D00, 0x4000)], "halves: \(half)")

        let starts: [UInt32] = (0..<100).map { $0 + 1 }
        var limit: UInt32 = 60
        let steps: [UInt32] = try compute("loops", starts, 200) { $0.setBytes(&limit, length: 4, index: 2) }
        let wanted = starts.flatMap { start -> [UInt32] in
            var n = start, count: UInt32 = 0, sum: UInt32 = 0
            while n != 1 && count < limit { n = n & 1 == 1 ? 3 * n + 1 : n / 2; count += 1 }
            for k in 0..<start where k % 3 != 0 && k <= 20 { sum += k }
            return [count, sum + [1000, 5000, 3000, 4000][Int(start % 4)]]
        }
        check(steps == wanted, "loops")

        let total = buffer([UInt32(0)]), sums = device.makeBuffer(length: 64 * 4, options: .storageModeShared)!
        let numbers = (0..<64).map { UInt32($0) }
        let state = try device.makeComputePipelineState(function: library.makeFunction(name: "sumOfGroup")!)
        let commands = queue.makeCommandBuffer()!, encoder = commands.makeComputeCommandEncoder()!
        encoder.setComputePipelineState(state)
        encoder.setBuffers([buffer(numbers), total, sums], offsets: [0, 0, 0], range: 0..<3)
        encoder.setThreadgroupMemoryLength(16 * 4, index: 0)
        encoder.dispatchThreadgroups(MTLSize(width: 4, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 1, depth: 1))
        encoder.endEncoding()
        finish(commands, "sumOfGroup")
        check(array(total) == [UInt32(2016)], "sumOfGroup: the atomic sum \(array(total, UInt32.self))")
        let wantedSums = (0..<64).map { (k: Int) -> UInt32 in
            let group = k / 16, sum = (group * 16 + 7) * 16 + 8
            return UInt32(sum * 100 + group)
        }
        check(array(sums) == wantedSums, "sumOfGroup: \(array(sums, UInt32.self))")

        for (on, k) in [(true, Float(3)), (false, 3)] {
            let values = MTLFunctionConstantValues()
            var on = on, k = k
            values.setConstantValue(&on, type: .bool, index: 0)
            values.setConstantValue(&k, type: .float, withName: "factor")
            near(try compute("constants", xs, 8, constants: values), xs.map { on ? $0 * k + 10 : $0 }, "constants \(on)")
        }

        var count = Int32(xs.count)
        let weights: [Float] = [0.1, 0.2, 0.4, 0.2, 0.1]
        near(try compute("blur", xs, 8) { $0.setBytes(&count, length: 4, index: 2) }, (0..<8).map { i in
            let at = i + (i & 3)
            return (-2...2).reduce(Float(0)) { $0 + xs[min(max(at + $1, 0), 7)] * weights[$1 + 2] }
        }, "blur")
    }

    func texture(_ format: MTLPixelFormat, _ width: Int, _ height: Int, _ usage: MTLTextureUsage, samples: Int = 1) -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
        d.usage = usage
        if samples > 1 { d.textureType = .type2DMultisample; d.sampleCount = samples; d.storageMode = .private }
        return device.makeTexture(descriptor: d)!
    }
    func pixels(_ t: MTLTexture) -> [Pixel] {
        var out = [Pixel](repeating: .zero, count: t.width * t.height)
        t.getBytes(&out, bytesPerRow: t.width * 4, from: MTLRegionMake2D(0, 0, t.width, t.height), mipmapLevel: 0)
        return out
    }
    /// Four by two texels, each its own colour.
    func picture() -> (MTLTexture, [Pixel]) {
        let t = texture(.rgba8Unorm, 4, 2, .shaderRead)
        let values: [Pixel] = (0..<8).map { (k: Int) -> Pixel in
            let red = UInt8(k * 30), blue = UInt8(k % 2 * 255)
            return Pixel(red, 255 - red, blue, 255)
        }
        t.replace(region: MTLRegionMake2D(0, 0, 4, 2), mipmapLevel: 0, withBytes: values, bytesPerRow: 16)
        return (t, values)
    }

    func textures() throws {
        let (from, values) = picture(), to = texture(.rgba8Unorm, 4, 2, [.shaderWrite, .shaderRead])
        let commands = queue.makeCommandBuffer()!, encoder = commands.makeComputeCommandEncoder()!
        encoder.setComputePipelineState(try device.makeComputePipelineState(function: library.makeFunction(name: "readWrite")!))
        encoder.setTextures([from, to], range: 0..<2)
        encoder.dispatchThreads(MTLSize(width: 4, height: 2, depth: 1), threadsPerThreadgroup: MTLSize(width: 2, height: 2, depth: 1))
        encoder.endEncoding()
        finish(commands, "readWrite")
        let mirrored = (0..<8).map { k -> Pixel in let v = values[k / 4 * 4 + 3 - k % 4]; return Pixel(255 - v.x, 255 - v.y, 255 - v.z, v.w) }
        check(pixels(to) == mirrored, "readWrite: \(pixels(to)), not \(mirrored)")

        let s = MTLSamplerDescriptor()
        s.minFilter = .linear; s.magFilter = .linear; s.sAddressMode = .mirrorRepeat; s.tAddressMode = .clampToZero
        let given = device.makeSamplerState(descriptor: s)!
        let at: [SIMD2<Float>] = [SIMD2(0.125, 0.25), SIMD2(0.25, 0.25), SIMD2(1.125, 0.75), SIMD2(-0.125, 0.5), SIMD2(0.5, 1.5)]
        let got: [SIMD4<Float>] = try compute("samples", at, 15) { $0.setTexture(from, index: 0); $0.setSamplerState(given, index: 0) }
        func texel(_ x: Int, _ y: Int) -> SIMD4<Float> { let v = values[y * 4 + x]; return SIMD4(Float(v.x), Float(v.y), Float(v.z), Float(v.w)) / 255 }
        let half = SIMD4<Float>(repeating: 0.5)
        let want: [SIMD4<Float>] = [
            texel(0, 0), texel(0, 0), texel(0, 0),
            texel(1, 0), (texel(0, 0) + texel(1, 0)) * half, (texel(0, 0) + texel(1, 0)) * half,
            texel(0, 1), texel(3, 1), texel(3, 1),
            texel(3, 1), (texel(0, 0) + texel(0, 1)) * half, (texel(0, 0) + texel(0, 1)) * half,
            texel(2, 1), (texel(1, 1) + texel(2, 1)) * half, .zero]
        near(got.flatMap { [$0.x, $0.y, $0.z, $0.w] }, want.flatMap { [$0.x, $0.y, $0.z, $0.w] }, "samples", by: 0.01)

        let f = library.makeFunction(name: "argumentBuffer")!, arguments = f.makeArgumentEncoder(bufferIndex: 0)
        let scene = device.makeBuffer(length: arguments.encodedLength, options: .storageModeShared)!, floats = buffer([Float(1), 2, 3, 4])
        arguments.setArgumentBuffer(scene, offset: 0)
        arguments.setBuffer(floats, offset: 4, index: 0)
        arguments.setTexture(from, index: 1)
        arguments.constantData(at: 2).storeBytes(of: 10, as: Float.self)
        let out: [Float] = try compute("argumentBuffer", [0, 0, 0] as [Float], 3) {
            $0.setBuffer(scene, offset: 0, index: 0)
            $0.useResource(floats, usage: .read)
            $0.useResource(from, usage: .read)
        }
        near(out, [20, 30, 40], "argumentBuffer")
    }

    /// Draws into a target of `size` pixels and gives back its pixels.
    func draw(_ what: String, _ vertex: String, _ fragment: String, size: Int = 32, format: MTLPixelFormat = .rgba8Unorm, second: Bool = false, samples: Int = 1,
              depth: MTLTexture? = nil, layout: MTLVertexDescriptor? = nil, blend: Bool = false, _ body: (MTLRenderCommandEncoder) -> Void) throws -> [[Pixel]] {
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: vertex)
        d.fragmentFunction = library.makeFunction(name: fragment)
        d.vertexDescriptor = layout
        d.rasterSampleCount = samples
        if let depth { d.depthAttachmentPixelFormat = depth.pixelFormat }
        let pass = MTLRenderPassDescriptor(), targets = (0..<(second ? 2 : 1)).map { _ in texture(format, size, size, [.renderTarget, .shaderRead]) }
        for (k, t) in targets.enumerated() {
            d.colorAttachments[k].pixelFormat = format
            d.colorAttachments[k].isBlendingEnabled = blend
            d.colorAttachments[k].sourceRGBBlendFactor = .one
            d.colorAttachments[k].destinationRGBBlendFactor = .oneMinusSourceAlpha
            d.colorAttachments[k].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            pass.colorAttachments[k].texture = samples > 1 ? texture(format, size, size, .renderTarget, samples: samples) : t
            pass.colorAttachments[k].resolveTexture = samples > 1 ? t : nil
            pass.colorAttachments[k].loadAction = .clear
            pass.colorAttachments[k].storeAction = samples > 1 ? .multisampleResolve : .store
            pass.colorAttachments[k].clearColor = MTLClearColor(red: 0, green: 0, blue: 1, alpha: 1)
        }
        if let depth { pass.depthAttachment.texture = depth; pass.depthAttachment.loadAction = .clear; pass.depthAttachment.storeAction = .store; pass.depthAttachment.clearDepth = 1 }
        let state = try device.makeRenderPipelineState(descriptor: d)
        let commands = queue.makeCommandBuffer()!, encoder = commands.makeRenderCommandEncoder(descriptor: pass)!
        encoder.setRenderPipelineState(state)
        if depth != nil {
            let s = MTLDepthStencilDescriptor()
            s.depthCompareFunction = .less; s.isDepthWriteEnabled = true
            encoder.setDepthStencilState(device.makeDepthStencilState(descriptor: s))
        }
        body(encoder)
        encoder.endEncoding()
        finish(commands, what)
        return targets.map(pixels)
    }

    func drawing() throws {
        let blue = Pixel(0, 0, 255, 255), green = Pixel(0, 255, 0, 255), red = Pixel(255, 0, 0, 255)
        // A square of two triangles over the middle quarter, its corners from a buffer with a layout, by an index.
        let layout = MTLVertexDescriptor()
        layout.attributes[0].format = .float2
        layout.attributes[1].format = .uchar4Normalized
        layout.attributes[1].offset = 8
        layout.layouts[0].stride = 12
        func corners(_ c: Pixel) -> MTLBuffer {
            buffer([(-0.5, -0.5), (0.5, -0.5), (-0.5, 0.5), (0.5, 0.5)].flatMap { (x: Float, y: Float) -> [UInt32] in
                [x.bitPattern, y.bitPattern, UInt32(c.x) | UInt32(c.y) << 8 | UInt32(c.z) << 16 | UInt32(c.w) << 24]
            })
        }
        var u = Uniforms()
        let indices = buffer([0, 1, 2, 2, 1, 3] as [UInt16])
        let square = try draw("square", "plainVertex", "plainFragment", layout: layout) {
            $0.setVertexBuffer(corners(red), offset: 0, index: 0)
            $0.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
            $0.drawIndexedPrimitives(type: .triangle, indexCount: 6, indexType: .uint16, indexBuffer: indices, indexBufferOffset: 0)
        }[0]
        for y in 0..<32 { for x in 0..<32 {
            let want = (8..<24).contains(x) && (8..<24).contains(y) ? red : blue
            check(square[y * 32 + x] == want, "square: \(square[y * 32 + x]) at \(x), \(y)")
        } }
        // Half of it covers with half its light, twice, so that a seam between the triangles would show.
        let glass = try draw("glass", "plainVertex", "plainFragment", samples: 4, layout: layout, blend: true) {
            $0.setVertexBuffer(corners(Pixel(128, 0, 0, 128)), offset: 0, index: 0)
            $0.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
            $0.drawIndexedPrimitives(type: .triangle, indexCount: 6, indexType: .uint16, indexBuffer: indices, indexBufferOffset: 0, instanceCount: 2)
        }[0]
        func isNear(_ a: Pixel, _ b: Pixel, _ by: Int = 2) -> Bool { (0..<4).allSatisfy { abs(Int(a[$0]) - Int(b[$0])) <= by } }
        check(isNear(glass[20 * 32 + 10], Pixel(128, 0, 127, 255)), "glass, once: \(glass[20 * 32 + 10])")
        check(isNear(glass[12 * 32 + 20], Pixel(192, 0, 63, 255)), "glass, twice: \(glass[12 * 32 + 20])")
        check(glass[31 * 32] == blue, "glass, beside it: \(glass[31 * 32])")

        var depth: Float = 0.25, tint = SIMD4<Float>(1, 1, 1, 1), size = SIMD2<Float>(32, 32)
        let (from, values) = picture(), s = MTLSamplerDescriptor(), nearest = device.makeSamplerState(descriptor: s)!
        let painted = try draw("textured", "screenVertex", "textured") {
            $0.setVertexBytes(&depth, length: 4, index: 0)
            $0.setFragmentTexture(from, index: 0)
            $0.setFragmentSamplerState(nearest, index: 0)
            $0.setFragmentBytes(&tint, length: 16, index: 0)
            $0.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }[0]
        for y in 0..<32 { for x in 0..<32 { check(painted[y * 32 + x] == values[y / 16 * 4 + x / 8], "textured: \(painted[y * 32 + x]) at \(x), \(y)") } }

        let whole: (MTLRenderCommandEncoder) -> Void = {
            $0.setVertexBytes(&depth, length: 4, index: 0)
            $0.setFragmentBytes(&size, length: 8, index: 0)
            $0.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        let round = try draw("disc", "screenVertex", "disc", whole)[0]
        check(round[0] == blue && isNear(round[16 * 32 + 16], Pixel(255, 128, 0, 255)), "disc: \(round[0]) \(round[16 * 32 + 16])")
        let covered = round.filter { $0.x > 127 }.count
        check(abs(covered - 545) < 40, "disc: \(covered) pixels")   // pi * 13.2²

        let slopes = try draw("slopes", "screenVertex", "slopes", whole)[0]
        check(slopes.allSatisfy { isNear($0, Pixel(255, 255, 255, 255)) }, "slopes: \(slopes[100])")

        let two = try draw("twoTargets", "screenVertex", "twoTargets", second: true, whole)
        check(isNear(two[0][3 * 32 + 5], Pixel(44, 28, 0, 255)) && isNear(two[1][3 * 32 + 5], Pixel(0, 28, 44, 255)), "twoTargets: \(two[0][101]) \(two[1][101])")

        // A depth of the fragment's own, from 0 on the left to 1 on the right, against what stands at a half.
        let depths = texture(.depth32Float, 32, 32, [.renderTarget, .shaderRead])
        depth = 0.5
        let cut = try draw("ownDepth", "screenVertex", "ownDepth", depth: depths) { whole($0); }[0]
        check(cut.allSatisfy { $0 == green }, "ownDepth: \(cut[0])")
        let shadow = try draw("shadowed", "screenVertex", "shadowed") { $0.setFragmentTexture(depths, index: 0); whole($0) }[0]
        check(shadow[40] == Pixel(0, 0, 0, 255) && shadow[60] == Pixel(255, 255, 255, 255), "shadowed: \(shadow[40]) \(shadow[60])")

        let front = try draw("facing", "screenVertex", "facing", whole)[0][0]
        let back = try draw("facing", "screenVertex", "facing") { $0.setFrontFacing(.counterClockwise); whole($0) }[0][0]
        check(Set([front, back]) == [green, red], "facing: \(front) \(back)")
        let culled = try draw("facing", "screenVertex", "facing") { $0.setCullMode(front == green ? .front : .back); whole($0) }[0][0]
        check(culled == blue, "facing, culled: \(culled)")
        print("a triangle that goes round clockwise on the screen is \(front == green ? "not " : "")the back")
    }
}

@main
struct CheckShaders {
    static func main() throws {
        setvbuf(stdout, nil, _IOLBF, 0)
        guard let device = MTLCreateSystemDefaultDevice() else { return print("no Metal device") }
        let c = try Checks(device)
        for (name, step) in [("kernels", c.kernels), ("textures", c.textures), ("drawing", c.drawing)] {
            print(name)
            try step()
        }
        print(failures == 0 ? "shaders checks passed" : "\(failures) shaders checks failed")
        exit(failures == 0 ? 0 : 1)
    }
}
