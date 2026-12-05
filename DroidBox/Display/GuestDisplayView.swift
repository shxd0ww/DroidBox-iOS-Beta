import SwiftUI
import MetalKit

/// Hosts the Metal view, turns touches into virtio-multitouch events and keys into virtio-keyboard events.
final class GuestDisplayView: UIView, UIKeyInput {
    private let mtk = MTKView()
    private(set) var renderer: MetalRenderer?
    weak var runner: VMRunner?

    private var slots: [ObjectIdentifier: (slot: Int32, tid: Int32)] = [:]
    private var nextTracking: Int32 = 1
    private let emptyInput = UIView()
    var softKeyboardShown = false { didSet { if oldValue != softKeyboardShown { reloadInputViews() } } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .black
        mtk.frame = bounds; mtk.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        mtk.isUserInteractionEnabled = false
        addSubview(mtk)
        renderer = MetalRenderer(view: mtk)
    }
    required init?(coder: NSCoder) { fatalError() }

    func requestDraw() { mtk.setNeedsDisplay() }

    // MARK: first responder (needed for hardware keys even when the soft keyboard is hidden)
    override var canBecomeFirstResponder: Bool { true }
    override var inputView: UIView? { softKeyboardShown ? nil : emptyInput }
    override func didMoveToWindow() { super.didMoveToWindow(); if window != nil { becomeFirstResponder() } }

    // UIKeyInput / UITextInputTraits
    var hasText: Bool { true }
    var keyboardType: UIKeyboardType = .asciiCapable
    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no

    func insertText(_ text: String) {
        for ch in text {
            guard let k = KeyMap.qcode(for: ch) else { continue }
            var seq = [String](); if k.shift { seq.append("shift") }; seq.append(k.name)
            runner?.tap(seq)
        }
    }
    func deleteBackward() { runner?.tap(["backspace"]) }

    // MARK: hardware keyboard
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) { forward(presses, down: true, event: event) { super.pressesBegan(presses, with: event) } }
    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) { forward(presses, down: false, event: event) { super.pressesEnded(presses, with: event) } }
    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) { forward(presses, down: false, event: event) { super.pressesCancelled(presses, with: event) } }

    private func forward(_ presses: Set<UIPress>, down: Bool, event: UIPressesEvent?, fallback: () -> Void) {
        var unhandled = false
        for p in presses {
            if let k = p.key, let n = KeyMap.name(forHID: Int(k.keyCode.rawValue)), runner?.key(n, down: down) == true { continue }
            unhandled = true
        }
        if unhandled { fallback() }
    }

    // MARK: touches
    private func guestPoint(_ t: UITouch) -> (Int32, Int32)? {
        guard let r = renderer, r.guestSize.width > 0 else { return nil }
        let fit = r.fitRect(in: bounds)
        let p = t.location(in: self)
        let x = ((p.x - fit.minX) / fit.width) * r.guestSize.width
        let y = ((p.y - fit.minY) / fit.height) * r.guestSize.height
        return (Int32(max(0, min(r.guestSize.width - 1, x))), Int32(max(0, min(r.guestSize.height - 1, y))))
    }

    private func send(_ touches: Set<UITouch>, type: Int32, release: Bool = false) {
        for t in touches {
            let id = ObjectIdentifier(t)
            guard let (x, y) = guestPoint(t) else { continue }
            if type == 0 {
                let used = Set(slots.values.map { $0.slot })
                guard let free = (0..<10).first(where: { !used.contains(Int32($0)) }) else { continue }   // virtio-multitouch has 10 slots
                slots[id] = (Int32(free), nextTracking); nextTracking += 1
            }
            guard let s = slots[id] else { continue }
            runner?.touch(type: type, slot: s.slot, trackingID: s.tid, x: x, y: y)
            if release { slots[id] = nil }
        }
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { send(touches, type: 0) }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { send(touches, type: 1) }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { send(touches, type: 2, release: true) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { send(touches, type: 3, release: true) }
}

struct GuestDisplay: UIViewRepresentable {
    let runner: VMRunner
    var softKeyboard: Bool

    func makeUIView(context: Context) -> GuestDisplayView {
        let v = GuestDisplayView(frame: .zero)
        v.runner = runner
        runner.onFrame = { [weak v] in v?.requestDraw() }
        return v
    }
    func updateUIView(_ v: GuestDisplayView, context: Context) { v.softKeyboardShown = softKeyboard }
}
