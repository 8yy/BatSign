//
//  SceneDelegate.swift
//  BatSign
//

import SwiftUI
import UIKit

/// Builds the app's single window and takes every URL iOS hands the scene.
///
/// With an explicit `UISceneDelegateClassName` in the scene manifest SwiftUI no
/// longer creates a window of its own, so the window is built here: a
/// `UIWindow` on the connected `UIWindowScene`, hosting `RootView`. Building it
/// here is also the only way a cold-launch document handoff is seen —
/// `scene(_:willConnectTo:options:)` receives `connectionOptions` before any
/// view exists, which is exactly when `.onOpenURL` cannot fire.
///
/// Every URL, whether it arrived with the connection or later through
/// `scene(_:openURLContexts:)`, goes to `BatSignURLDispatcher` so a share from
/// Telegram and a scheme link tapped in Safari take the same path as the
/// SwiftUI one.
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
	var window: UIWindow?

	func scene(
		_ scene: UIScene,
		willConnectTo session: UISceneSession,
		options connectionOptions: UIScene.ConnectionOptions
	) {
		guard let windowScene = scene as? UIWindowScene else { return }

		let window = UIWindow(windowScene: windowScene)
		window.rootViewController = UIHostingController(rootView: RootView())
		self.window = window
		window.makeKeyAndVisible()

		for context in connectionOptions.urlContexts {
			BatSignURLDispatcher.handle(context.url)
		}
	}

	func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
		for context in URLContexts {
			BatSignURLDispatcher.handle(context.url)
		}
	}

	func sceneDidBecomeActive(_ scene: UIScene) {
		ExternalIPAImport.shared.recoverInboxImports()
	}
}
