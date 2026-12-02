import SwiftUI
import AppKit
import QuartzCore
import SparkKit

/// The app's own icon with a glow behind it that breathes (the welcome page, the login card,
/// the local-mode cards). Only the glow moves; the icon stands still. The numbers and the rule
/// for when it moves are SparkKit's `BreathingGlow`; the colour is `BreathingGlow.colorHex`.
///
/// The glow is ONE Core Animation layer (a shadow in the icon's shape) whose animation is added
/// when someone can see it and removed when not: nothing runs per frame in the app's process,
/// and nothing at all with Reduce Motion, a hidden, minimised or covered window, an inactive
/// app or scene, or when the view is gone. Hidden from accessibility, as the plain icon was.
struct BreathingAppIcon: View {
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable().interpolation(.high)
            .frame(width: size, height: size)
            .background {
                // Larger than the icon so that the glow has room; it takes no room in the layout.
                BreathingGlowRepresentable(iconSide: size, reduceMotion: reduceMotion, sceneActive: scenePhase == .active)
                    .frame(width: size * BreathingGlowView.canvas, height: size * BreathingGlowView.canvas)
                    .allowsHitTesting(false)
            }
            .accessibilityHidden(true)
    }
}

private struct BreathingGlowRepresentable: NSViewRepresentable {
    let iconSide: CGFloat
    let reduceMotion: Bool
    let sceneActive: Bool

    func makeNSView(context: Context) -> BreathingGlowView { BreathingGlowView() }

    func updateNSView(_ view: BreathingGlowView, context: Context) {
        view.iconSide = iconSide
        view.reduceMotion = reduceMotion
        view.sceneActive = sceneActive
        view.refresh()
    }

    static func dismantleNSView(_ view: BreathingGlowView, coordinator: ()) { view.stopObserving() }
}

/// The glow's layer and the one place that adds or removes its animation.
final class BreathingGlowView: NSView {
    /// The view's side as a multiple of the icon's, so that the glow is not cut.
    static let canvas: CGFloat = 2.4
    private static let animationKey = "breath"

    var iconSide: CGFloat = 64
    var reduceMotion = false
    var sceneActive = true
    private let glow = CALayer()
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    /// Whether the animation is on the layer right now (for the debug read-out and tests by hand).
    private(set) var isBreathing = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        glow.masksToBounds = false
        glow.shadowOffset = .zero
        let rgb = BreathingGlow.rgb
        glow.shadowColor = CGColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
        layer?.addSublayer(glow)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        glow.frame = bounds
        // The icon's own body inside its canvas (macOS icon grid: 824 of 1024, corner 185).
        let body = CGRect(x: bounds.midX - iconSide / 2, y: bounds.midY - iconSide / 2, width: iconSide, height: iconSide)
            .insetBy(dx: iconSide * 0.11, dy: iconSide * 0.11)
        glow.shadowPath = CGPath(roundedRect: body, cornerWidth: body.width * 0.225, cornerHeight: body.width * 0.225, transform: nil)
        CATransaction.commit()
        refresh()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopObserving()
        if let window {
            let center = NotificationCenter.default
            let names: [(Notification.Name, AnyObject?)] = [
                (NSWindow.didChangeOcclusionStateNotification, window),
                (NSApplication.didBecomeActiveNotification, nil), (NSApplication.didResignActiveNotification, nil),
                (NSApplication.didHideNotification, nil), (NSApplication.didUnhideNotification, nil),
            ]
            for (name, object) in names {
                observers.append((center, center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.refresh() }
                }))
            }
            // Reduce Motion switched while the view is up (SwiftUI's environment says it too).
            let workspace = NSWorkspace.shared.notificationCenter
            observers.append((workspace, workspace.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                    self?.refresh()
                }
            }))
        }
        refresh()
    }

    override func viewDidHide() { super.viewDidHide(); refresh() }
    override func viewDidUnhide() { super.viewDidUnhide(); refresh() }

    func stopObserving() {
        for (center, token) in observers { center.removeObserver(token) }
        observers = []
        if window == nil { setBreathing(false) }
    }

    /// Adds or removes the animation by the one rule (`BreathingGlow.animates`).
    func refresh() {
        let conditions = BreathingGlow.Conditions(
            reduceMotion: reduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            inWindow: window != nil && !isHiddenOrHasHiddenAncestor,
            windowVisible: window?.occlusionState.contains(.visible) ?? false,
            appActive: NSApp.isActive, sceneActive: sceneActive)
        setBreathing(BreathingGlow.animates(conditions))
    }

    private func setBreathing(_ on: Bool) {
        let side = Double(iconSide)
        // The resting look is the layer's own values: what shows whenever no animation is on it.
        CATransaction.begin(); CATransaction.setDisableActions(true)
        glow.shadowOpacity = Float(BreathingGlow.restStrength)
        glow.shadowRadius = BreathingGlow.restRadius(iconSide: side)
        CATransaction.commit()
        guard on != isBreathing || (on && glow.animation(forKey: Self.animationKey) == nil) else { return }
        isBreathing = on
        glow.removeAnimation(forKey: Self.animationKey)
        guard on else { return }
        func half(_ keyPath: String, _ from: Double, _ to: Double) -> CABasicAnimation {
            let animation = CABasicAnimation(keyPath: keyPath)
            animation.fromValue = from; animation.toValue = to
            return animation
        }
        let radius = BreathingGlow.radius(iconSide: side)
        let group = CAAnimationGroup()
        group.animations = [half("shadowOpacity", BreathingGlow.strength.lowerBound, BreathingGlow.strength.upperBound),
                            half("shadowRadius", radius.lowerBound, radius.upperBound)]
        group.duration = BreathingGlow.breath / 2      // in; then the same way out
        group.autoreverses = true
        group.repeatCount = .infinity
        group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        glow.add(group, forKey: Self.animationKey)
    }
}
