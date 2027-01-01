// What Metal has for Swift since the release whose overlay is built: lists where Objective-C takes a pointer and a count, and ranges.
import Foundation
import Metal

extension MTLRenderCommandEncoder {
    public func useResources(_ resources: [any MTLResource], usage: MTLResourceUsage, stages: MTLRenderStages) {
        __use(resources, count: resources.count, usage: usage, stages: stages)
    }

    public func useHeaps(_ heaps: [any MTLHeap], stages: MTLRenderStages) { __use(heaps, count: heaps.count, stages: stages) }
}

extension MTLTexture {
    public func makeTextureView(pixelFormat: MTLPixelFormat, textureType: MTLTextureType, levels levelRange: Range<Int>, slices sliceRange: Range<Int>,
                                swizzle: MTLTextureSwizzleChannels) -> (any MTLTexture)? {
        __newTextureView(with: pixelFormat, textureType: textureType, levels: NSRange(levelRange), slices: NSRange(sliceRange), swizzle: swizzle)
    }
}

extension MTLArgumentEncoder {
    public func setRenderPipelineStates(_ pipelines: [(any MTLRenderPipelineState)?], range: Range<Int>) {
        __setRenderPipelineStates(pipelines, with: NSRange(range))
    }

    public func setComputePipelineStates(_ pipelines: [(any MTLComputePipelineState)?], range: Range<Int>) {
        __setComputePipelineStates(pipelines, with: NSRange(range))
    }
}

// Residency sets and Metal 4: ranges and lists.
extension MTLResidencySet {
    public func addAllocations(_ allocations: [any MTLAllocation]) { __add(allocations, count: allocations.count) }
    public func removeAllocations(_ allocations: [any MTLAllocation]) { __remove(allocations, count: allocations.count) }
}

extension MTLCommandQueue {
    public func addResidencySets(_ residencySets: [any MTLResidencySet]) { __add(residencySets, count: residencySets.count) }
    public func removeResidencySets(_ residencySets: [any MTLResidencySet]) { __remove(residencySets, count: residencySets.count) }
}

extension MTLCommandBuffer {
    public func useResidencySets(_ residencySets: [any MTLResidencySet]) { __use(residencySets, count: residencySets.count) }
}

@available(iOS 26.0, *)
extension MTL4CommandQueue {
    public func commit(_ commandBuffers: [any MTL4CommandBuffer], options: MTL4CommitOptions? = nil) { __commit(commandBuffers, count: commandBuffers.count, options: options) }
    public func addResidencySets(_ residencySets: [any MTLResidencySet]) { __add(residencySets, count: residencySets.count) }
    public func removeResidencySets(_ residencySets: [any MTLResidencySet]) { __remove(residencySets, count: residencySets.count) }
}

@available(iOS 26.0, *)
extension MTL4CommandBuffer {
    public func makeRenderCommandEncoder(descriptor: MTL4RenderPassDescriptor) -> (any MTL4RenderCommandEncoder)? { __renderCommandEncoder(with: descriptor) }
    public func resolveCounterHeap(_ counterHeap: any MTL4CounterHeap, range: Range<Int>, buffer: MTL4BufferRange, fenceToWait: (any MTLFence)? = nil,
                                   fenceToUpdate: (any MTLFence)? = nil) {
        __resolve(counterHeap, with: NSRange(range), intoBuffer: buffer, wait: fenceToWait, update: fenceToUpdate)
    }
    public func useResidencySets(_ residencySets: [any MTLResidencySet]) { __use(residencySets, count: residencySets.count) }
}

@available(iOS 26.0, *)
extension MTL4CommandEncoder {
    public func barrier(afterQueueStages: MTLStages, beforeStages: MTLStages, visibilityOptions: MTL4VisibilityOptions = .device) {
        __barrier(afterQueue: afterQueueStages, before: beforeStages, visibilityOptions: visibilityOptions)
    }

    public func barrier(afterStages: MTLStages, beforeQueueStages: MTLStages, visibilityOptions: MTL4VisibilityOptions = .device) {
        __barrier(after: afterStages, beforeQueue: beforeQueueStages, visibilityOptions: visibilityOptions)
    }

    public func barrier(afterEncoderStages: MTLStages, beforeEncoderStages: MTLStages, visibilityOptions: MTL4VisibilityOptions = .device) {
        __barrier(afterEncoderStages: afterEncoderStages, beforeEncoderStages: beforeEncoderStages, visibilityOptions: visibilityOptions)
    }
}

@available(iOS 26.0, *)
extension MTL4RenderCommandEncoder {
    public func setViewports(_ viewports: [MTLViewport]) { __setViewports(viewports, count: viewports.count) }
    public func setScissorRects(_ scissorRects: [MTLScissorRect]) { __setScissorRects(scissorRects, count: scissorRects.count) }
    public func executeCommands(buffer: any MTLIndirectCommandBuffer, range: Range<Int>) { __executeCommands(in: buffer, with: NSRange(range)) }
}

@available(iOS 26.0, *)
extension MTL4ComputeCommandEncoder {
    public func executeCommands(buffer: any MTLIndirectCommandBuffer, range: Range<Int>) { __executeCommands(in: buffer, with: NSRange(range)) }
    public func fill(buffer: any MTLBuffer, range: Range<Int>, value: UInt8) { __fill(buffer, range: NSRange(range), value: value) }
    public func resetCommands(buffer: any MTLIndirectCommandBuffer, range: Range<Int>) { __resetCommands(in: buffer, with: NSRange(range)) }
    public func optimizeCommands(buffer: any MTLIndirectCommandBuffer, range: Range<Int>) { __optimizeIndirectCommandBuffer(buffer, with: NSRange(range)) }
    public func copyCommands(sourceBuffer: any MTLIndirectCommandBuffer, sourceRange: Range<Int>, destinationBuffer: any MTLIndirectCommandBuffer, destinationIndex: Int) {
        __copy(sourceBuffer, sourceRange: NSRange(sourceRange), destination: destinationBuffer, destinationIndex: destinationIndex)
    }
}

@available(iOS 26.0, *)
extension MTL4CounterHeap {
    public func resolveCounterRange(_ range: Range<Int>) throws -> Data? { __resolveCounterRange(NSRange(range)) }
    public func invalidateCounterRange(_ range: Range<Int>) { __invalidateCounterRange(NSRange(range)) }
}

@available(iOS 26.0, *)
extension MTL4Compiler {
    public func makeComputePipelineState(descriptor: MTL4ComputePipelineDescriptor, compilerTaskOptions: MTL4CompilerTaskOptions? = nil) throws -> any MTLComputePipelineState {
        try __newComputePipelineState(with: descriptor, compilerTaskOptions: compilerTaskOptions)
    }

    public func makeRenderPipelineState(descriptor: MTL4PipelineDescriptor, compilerTaskOptions: MTL4CompilerTaskOptions? = nil) throws -> any MTLRenderPipelineState {
        try __newRenderPipelineState(with: descriptor, compilerTaskOptions: compilerTaskOptions)
    }

    public func makeComputePipelineState(descriptor: MTL4ComputePipelineDescriptor, compilerTaskOptions: MTL4CompilerTaskOptions? = nil) async throws -> any MTLComputePipelineState {
        try await withCheckedThrowingContinuation { done in
            _ = __newComputePipelineState(with: descriptor, compilerTaskOptions: compilerTaskOptions) { state, error in done.resume(with: made(state, error)) }
        }
    }

    public func makeRenderPipelineState(descriptor: MTL4PipelineDescriptor, compilerTaskOptions: MTL4CompilerTaskOptions? = nil) async throws -> any MTLRenderPipelineState {
        try await withCheckedThrowingContinuation { done in
            _ = __newRenderPipelineState(with: descriptor, compilerTaskOptions: compilerTaskOptions) { state, error in done.resume(with: made(state, error)) }
        }
    }

    public func makeRenderPipelineStateBySpecialization(descriptor: MTL4PipelineDescriptor, pipeline: any MTLRenderPipelineState) throws -> any MTLRenderPipelineState {
        try __newRenderPipelineStateBySpecialization(with: descriptor, pipeline: pipeline)
    }
}

private func made<State>(_ state: State?, _ error: (any Error)?) -> Result<State, any Error> {
    state.map(Result.success) ?? .failure(error ?? MTLLibraryError(.internal))
}
