// Swift Observation support for AVPlayer, AVPlayerItem, and AVPlayerItemTrack (opted in via AVPlayer.isObservationEnabled).
import AVFoundation
import Foundation
import ObjectiveC
import Observation

extension AVPlayer: Observable {}
extension AVPlayerItem: Observable {}
extension AVPlayerItemTrack: Observable {}

private final class RegistrarBox {
    let registrar = ObservationRegistrar()
}

private var registrarKey: UInt8 = 0
private let registrarLock = NSLock()

private func registrar(for object: AnyObject) -> ObservationRegistrar {
    registrarLock.lock()
    defer { registrarLock.unlock() }
    if let box = objc_getAssociatedObject(object, &registrarKey) as? RegistrarBox {
        return box.registrar
    }
    let box = RegistrarBox()
    objc_setAssociatedObject(object, &registrarKey, box, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    return box.registrar
}

private typealias AccessFn = @convention(c) (AnyObject, UnsafePointer<CChar>) -> Void
private typealias ChangeFn = @convention(c) (AnyObject, UnsafePointer<CChar>, ObjCBool) -> Void

@_silgen_name("ApxAVSetObservationHooks")
private func setObservationHooks(_ access: AccessFn, _ change: ChangeFn)

@inline(__always)
private func notify<S: Observable, V>(_ subject: S, _ keyPath: KeyPath<S, V>, _ kind: Int) {
    let reg = registrar(for: subject as AnyObject)
    if kind == 0 {
        reg.access(subject, keyPath: keyPath)
    } else if kind == 1 {
        reg.willSet(subject, keyPath: keyPath)
    } else {
        reg.didSet(subject, keyPath: keyPath)
    }
}

private func dispatchPlayer(_ p: AVPlayer, _ key: String, _ kind: Int) {
    switch key {
    case "rate": notify(p, \.rate, kind)
    case "status": notify(p, \.status, kind)
    case "error": notify(p, \.error, kind)
    case "timeControlStatus": notify(p, \.timeControlStatus, kind)
    case "reasonForWaitingToPlay": notify(p, \.reasonForWaitingToPlay, kind)
    case "currentItem": notify(p, \.currentItem, kind)
    case "volume": notify(p, \.volume, kind)
    case "muted", "isMuted": notify(p, \.isMuted, kind)
    case "defaultRate": notify(p, \.defaultRate, kind)
    default: break
    }
}

private func dispatchItem(_ item: AVPlayerItem, _ key: String, _ kind: Int) {
    switch key {
    case "status": notify(item, \.status, kind)
    case "error": notify(item, \.error, kind)
    case "duration": notify(item, \.duration, kind)
    case "presentationSize": notify(item, \.presentationSize, kind)
    case "tracks": notify(item, \.tracks, kind)
    case "loadedTimeRanges": notify(item, \.loadedTimeRanges, kind)
    case "seekableTimeRanges": notify(item, \.seekableTimeRanges, kind)
    case "playbackLikelyToKeepUp", "isPlaybackLikelyToKeepUp": notify(item, \.isPlaybackLikelyToKeepUp, kind)
    case "playbackBufferEmpty", "isPlaybackBufferEmpty": notify(item, \.isPlaybackBufferEmpty, kind)
    case "playbackBufferFull", "isPlaybackBufferFull": notify(item, \.isPlaybackBufferFull, kind)
    default: break
    }
}

private func dispatchTrack(_ track: AVPlayerItemTrack, _ key: String, _ kind: Int) {
    switch key {
    case "enabled", "isEnabled": notify(track, \.isEnabled, kind)
    case "currentVideoFrameRate": notify(track, \.currentVideoFrameRate, kind)
    default: break
    }
}

private let observeAccess: AccessFn = { obj, keyPtr in
    let key = String(cString: keyPtr)
    if let p = obj as? AVPlayer { dispatchPlayer(p, key, 0) }
    else if let item = obj as? AVPlayerItem { dispatchItem(item, key, 0) }
    else if let track = obj as? AVPlayerItemTrack { dispatchTrack(track, key, 0) }
}

private let observeChange: ChangeFn = { obj, keyPtr, will in
    let key = String(cString: keyPtr)
    let kind = will.boolValue ? 1 : 2
    if let p = obj as? AVPlayer { dispatchPlayer(p, key, kind) }
    else if let item = obj as? AVPlayerItem { dispatchItem(item, key, kind) }
    else if let track = obj as? AVPlayerItemTrack { dispatchTrack(track, key, kind) }
}

@_cdecl("ApxAVInstallObservation")
public func _apxAVInstallObservation() {
    setObservationHooks(observeAccess, observeChange)
}
