// simd from Swift, and what goes between its types and SceneKit's.
import Foundation
import GLKit
import MetalKit
import ModelIO
import SceneKit.ModelIO
import SceneKit
import simd

nonisolated(unsafe) var passed = 0, failed = 0
func expect<T: Equatable>(_ got: T, _ want: T, line: Int = #line) {
  if got == want { passed += 1 } else { failed += 1; print("FAIL main.swift:\(line): got \(got), not \(want)") }
}
func near<V: SIMD>(_ got: V, _ want: V, line: Int = #line) where V.Scalar: BinaryFloatingPoint {
  for i in got.indices where !(abs(got[i] - want[i]) < 1e-4) { failed += 1; print("FAIL main.swift:\(line): got \(got), not \(want)"); return }
  passed += 1
}

let a = SIMD3<Float>(1, 2, 3), b = SIMD3<Float>(4, 5, 6)
expect(dot(a, b), 32); expect(cross(a, b), SIMD3(-3, 6, -3)); expect(length_squared(a), 14); expect(simd_reduce_max(a), 3)
expect(simd.abs(SIMD3<Float>(-1, 2, -3)), a); expect(simd.min(a, 2), SIMD3(1, 2, 2)); expect(clamp(b, min: 4.5, max: 5.5), SIMD3(4.5, 5, 5.5))
expect(mix(a, b, t: 0.5), SIMD3(2.5, 3.5, 4.5)); expect(reflect(SIMD2<Double>(1, -1), n: SIMD2(0, 1)), SIMD2(1, 1)); expect(distance(SIMD2<Float>(0, 3), SIMD2(4, 0)), 5)
near(normalize(SIMD3<Float>(0, 3, 4)), SIMD3(0, 0.6, 0.8)); expect(sign(SIMD2<Float>(-2, 0)), SIMD2(-1, 0)); expect(step(SIMD2<Float>(1, 3), edge: SIMD2(2, 2)), SIMD2(0, 1))

// A matrix is a list of columns; m[1][2] and m[1, 2] are the third number of the second one.
let m = float4x4(rows: [SIMD4(2, 0, 0, 5), SIMD4(0, 3, 0, 6), SIMD4(0, 0, 4, 7), SIMD4(0, 0, 0, 1)])
expect(m[3], SIMD4(5, 6, 7, 1)); expect(m.columns.3.y, 6); expect(m[3, 2], 7); expect(m * SIMD4(1, 1, 1, 1), SIMD4(7, 9, 11, 1))
expect(m.determinant, 24); expect(m.transpose[0], SIMD4(2, 0, 0, 5)); expect(m * matrix_identity_float4x4 == m, true); expect((m + m)[0], SIMD4(4, 0, 0, 0))
let back = m * m.inverse
for i in 0..<4 { near(back[i], matrix_identity_float4x4[i]) }
let wide = float3x2([SIMD2(1, 2), SIMD2(3, 4), SIMD2(5, 6)])
expect(wide * SIMD3(1, 1, 1), SIMD2(9, 12)); expect(wide.transpose * SIMD2(1, 0), SIMD3(1, 3, 5)); expect((wide * wide.transpose)[0], SIMD2(35, 44))
expect(double2x2(diagonal: SIMD2(2, 3)) * SIMD2(1, 1), SIMD2(2, 3)); expect("\(float2x2(1))", "simd_float2x2([[1.0, 0.0], [0.0, 1.0]])")

// Quaternions: a quarter turn about z takes x to y; the right one of a product turns first.
let q = simd_quatf(angle: .pi / 2, axis: SIMD3(0, 0, 1)), r = simd_quatf(angle: .pi / 2, axis: SIMD3(1, 0, 0))
near(q.act(SIMD3(1, 0, 0)), SIMD3(0, 1, 0)); near((r * q).act(SIMD3(1, 0, 0)), SIMD3(0, 0, 1)); near(SIMD2(q.angle, q.length), SIMD2(.pi / 2, 1)); near(q.axis, SIMD3(0, 0, 1))
near((q * q.inverse).vector, SIMD4(0, 0, 0, 1)); near(simd_slerp(simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), q, 0.5).act(SIMD3(1, 0, 0)), SIMD3(0.70711, 0.70711, 0))
near(float3x3(q) * SIMD3(1, 0, 0), SIMD3(0, 1, 0)); near(simd_quatf(float3x3(q)).vector, q.vector); near(simd_quatf(from: SIMD3(1, 0, 0), to: SIMD3(0, 1, 0)).vector, q.vector)

// SceneKit
let node = SCNNode()
node.simdPosition = a; expect(node.position.y, 2); node.simdOrientation = q
near(node.simdConvertPosition(SIMD3(1, 0, 0), to: nil), SIMD3(1, 3, 3)); expect(float4x4(SCNMatrix4MakeTranslation(1, 2, 3))[3], SIMD4(1, 2, 3, 1)); expect(SCNMatrix4(m).m43, 7); expect(double4x4(SCNMatrix4(m)) * SIMD4(1, 1, 1, 1), SIMD4(7, 9, 11, 1))
expect(SIMD3<Float>(SCNVector3(1, 2, 3)), a)
let list = [SCNVector3(1, 2, 3), SCNVector3(4, 5, 6)] as NSArray  // as Objective-C sees them
expect((list[1] as? NSValue)?.scnVector3Value.z, 6); expect((list as? [SCNVector3])?.first?.x, 1); expect(list as? [SCNVector4] == nil, true)
let move = CABasicAnimation(keyPath: "position"); move.toValue = SCNVector3(7, 8, 9)
expect((move.toValue as? SCNVector3)?.y, 8); expect((NSValue(scnMatrix4: SCNMatrix4MakeScale(2, 2, 2)) as Any as? SCNMatrix4)?.m11, 2)
let g = GLKMatrix4MakeTranslation(5, 6, 7), h = GLKMatrix4GetColumn(g, 3)
expect(g[12], 5); expect(h[1], 6); expect(GLKQuaternionMakeWithAngleAndAxis(0, 0, 0, 1)[3], 1); expect(GLKMatrix3Identity[4], 1); expect(MemoryLayout<SCNFloat>.size, 4)

// Model I/O and MetalKit
let turns = MDLMatrix4x4Array(elementCount: 2)
turns.float4x4Array = [m, matrix_identity_float4x4]; expect(turns.float4x4Array[0] == m, true); expect(turns.double4x4Array[0][3], SIMD4(5, 6, 7, 1))
let lift = MDLAnimatedVector3(); lift.setFloat3(a, atTime: 0); lift.setFloat3(b, atTime: 1); near(lift.float3Value(atTime: 0.5), SIMD3(2.5, 3.5, 4.5))
expect(lift.times, [0, 1])
if let device = MTLCreateSystemDefaultDevice() {
  let asset = MDLAsset(bufferAllocator: MTKMeshBufferAllocator(device: device))
  asset.add(MDLMesh(boxWithExtent: SIMD3(1, 2, 3), segments: SIMD3(1, 1, 1), inwardNormals: false, geometryType: .triangles, allocator: MTKMeshBufferAllocator(device: device)))
  let made = try MTKMesh.newMeshes(asset: asset, device: device)
    expect(made.modelIOMeshes.count, 1); expect(made.metalKitMeshes[0].submeshes[0].indexCount, 36); expect(made.metalKitMeshes[0].vertexBuffers[0].buffer.length > 0, true)
  let layout = try MTKMetalVertexDescriptorFromModelIOWithError(made.modelIOMeshes[0].vertexDescriptor)
  expect(layout?.attributes[0].format, .float3); expect(asset.boundingBox.maxBounds, SIMD3(0.5, 1, 1.5))
  expect(SCNScene(mdlAsset: asset).rootNode.childNodes.count, 1)
}
print("DONE \(passed) passed, \(failed) failed")
