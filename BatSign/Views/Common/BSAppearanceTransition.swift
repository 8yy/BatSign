//
//  BSAppearanceTransition.swift
//  BatSign
//

import SwiftUI
import UIKit

/// Preserve the established UIKit values: 0 follows the system, 1 light, 2 dark.
@MainActor
enum BSAppearanceStyle {
	static let key = "BatSign.userInterfaceStyle"

	static var stored: Int {
		get {
			let raw = UserDefaults.standard.object(forKey: key) as? Int ?? 0
			return UIUserInterfaceStyle(rawValue: raw)?.rawValue ?? 0
		}
		set {
			guard UIUserInterfaceStyle(rawValue: newValue) != nil, newValue != stored else { return }
			BSAppearanceTransition.crossfade()
			UserDefaults.standard.set(newValue, forKey: key)
		}
	}

	static var colorScheme: ColorScheme? {
		switch stored {
		case UIUserInterfaceStyle.light.rawValue: return .light
		case UIUserInterfaceStyle.dark.rawValue: return .dark
		default: return nil
		}
	}
}

/// In-memory, noninteractive snapshots exist only during a foreground style fade.
/// RootView cancels them before inactivity, backgrounding or protected-data loss.
@MainActor
enum BSAppearanceTransition {
	static let duration: TimeInterval = 0.28
	private static var _activeSnapshots: [UIView] = []

	static func cancel() {
		for snapshot in _activeSnapshots {
			snapshot.layer.removeAllAnimations()
			snapshot.removeFromSuperview()
		}
		_activeSnapshots.removeAll()
	}

	/// Called before writing the new style so the old trait state is captured.
	static func crossfade() {
		// Remove the previous fade before taking another snapshot, never after.
		cancel()
		guard !UIAccessibility.isReduceMotionEnabled,
			  UIApplication.shared.applicationState == .active,
			  UIApplication.shared.isProtectedDataAvailable else { return }

		let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
		for scene in scenes where scene.activationState == .foregroundActive {
			for window in scene.windows where !window.isHidden && window.alpha > 0 && window.windowLevel == .normal {
				guard !window.screen.isCaptured,
					  let snapshot = window.snapshotView(afterScreenUpdates: false) else { continue }
				snapshot.frame = window.bounds
				snapshot.autoresizingMask = [.flexibleWidth, .flexibleHeight]
				snapshot.isUserInteractionEnabled = false
				snapshot.accessibilityElementsHidden = true
				window.addSubview(snapshot)
				_activeSnapshots.append(snapshot)
			}
		}

		let snapshots = _activeSnapshots
		DispatchQueue.main.async {
			guard UIApplication.shared.applicationState == .active,
				  !UIAccessibility.isReduceMotionEnabled else {
				cancel()
				return
			}
			for snapshot in snapshots where snapshot.superview != nil {
				UIView.animate(
					withDuration: duration,
					delay: 0,
					options: [.curveEaseInOut, .allowUserInteraction, .beginFromCurrentState]
				) {
					snapshot.alpha = 0
				} completion: { _ in
					snapshot.removeFromSuperview()
					_activeSnapshots.removeAll { $0 === snapshot }
				}
			}
		}
	}
}
