import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate {
    static var orientationMask: UIInterfaceOrientationMask = .all
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask { Self.orientationMask }
}

enum OrientationController {
    enum Lock { case free, portrait, landscape }

    static func apply(_ lock: Lock) {
        switch lock {
        case .free: AppDelegate.orientationMask = .all
        case .portrait: AppDelegate.orientationMask = .portrait
        case .landscape: AppDelegate.orientationMask = .landscape
        }
        let target: UIInterfaceOrientation = lock == .landscape ? .landscapeRight : .portrait
        if #available(iOS 16.0, *) {
            guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: AppDelegate.orientationMask)) { _ in }
            scene.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        } else {
            if lock != .free { UIDevice.current.setValue(target.rawValue, forKey: "orientation") }
            UIViewController.attemptRotationToDeviceOrientation()
        }
    }
    static func toggle() {
        let landscape = UIApplication.shared.windows.first?.bounds.width ?? 0 > (UIApplication.shared.windows.first?.bounds.height ?? 0)
        apply(landscape ? .portrait : .landscape)
    }
}
