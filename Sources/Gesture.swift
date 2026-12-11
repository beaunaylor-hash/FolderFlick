import AppKit
import ApplicationServices

final class HoldGesture {
    var prepare: ((URL) -> Void)?
    var present: ((URL, CGPoint) -> Bool)?
    var hover: ((CGPoint) -> Void)?
    var release: ((CGPoint?) -> Void)?
    private var tap: CFMachPort?
    private var loopSource: CFRunLoopSource?
    private var origin: CGPoint?
    private var ticket = 0
    private var active = false
    var isRunning: Bool { tap != nil }

    func start() {
        guard tap == nil, AXIsProcessTrusted() else { return }
        let types: [CGEventType] = [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                  options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, ref in
            guard let ref else { return Unmanaged.passUnretained(event) }
            let gesture = Unmanaged<HoldGesture>.fromOpaque(ref).takeUnretainedValue()
            return gesture.handle(type, event) ? nil : Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        tap = port
        loopSource = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), loopSource, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    func cancel() {
        ticket += 1
        origin = nil
        if active { active = false; release?(nil) }
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            cancel()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        let point = event.location
        switch type {
        case .leftMouseDown:
            cancel()
            guard event.getIntegerValueField(.mouseEventClickState) == 1,
                  event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]).isEmpty else { return false }
            origin = point
            let current = ticket
            let revealTime = DispatchTime.now() + 0.45
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                guard let self, self.ticket == current, self.origin != nil,
                      CGEventSource.buttonState(.combinedSessionState, button: .left),
                      let hit = FinderHit.at(point) else { return }
                func show(_ url: URL?) {
                    guard let url, self.ticket == current, self.origin != nil,
                          CGEventSource.buttonState(.combinedSessionState, button: .left) else { return }
                    self.prepare?(url)
                    DispatchQueue.main.asyncAfter(deadline: revealTime) {
                        guard self.ticket == current, self.origin != nil,
                              CGEventSource.buttonState(.combinedSessionState, button: .left) else { return }
                        self.active = self.present?(url, point) == true
                    }
                }
                switch hit {
                case .file(let url): show(url)
                case .names(let names): FinderHit.selectedFile(matching: names, completion: show)
                }
            }
        case .leftMouseDragged:
            if active { hover?(point); return true }
            if let origin, hypot(point.x - origin.x, point.y - origin.y) > 5 { cancel() }
        case .leftMouseUp:
            let wasActive = active
            let moved = origin.map { hypot(point.x - $0.x, point.y - $0.y) > 5 } ?? false
            active = false
            cancel()
            if wasActive {
                // Finish Finder's original press; do filesystem work outside the event tap.
                release?(moved ? point : nil)
            }
        case .rightMouseDown: cancel()
        default: break
        }
        return false
    }
}
