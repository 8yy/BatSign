//
//  ExtendedTabbarView.swift
//  BatSign
//
//  Created by samara on 5/17/24.
//  Copyright (c) 2024 Samara M (khcrysalis)
//
//  iOS 18+ implementation of the reference three-tab bar: Sources, Apps,
//  Settings.
//
//  The bar uses a neutral selection tint. Each destination restores the app's
//  accent in its own subtree.
//
//  The bar's surface: on 26+ the system's floating Liquid Glass is the real
//  surface and is left alone. On 18–25 this bar is still drawn by UIKit, so
//  `BSSurfaceTabBar.apply()` hands it the chosen glass level's material and
//  fill, the rim hairline, and an opaque fallback under Reduce Transparency —
//  the same call `TabbarView` makes, because it is the same bar.
//

import SwiftUI
import UIKit

@available(iOS 18, *)
struct ExtendedTabbarView: View {
	@AppStorage("BatSign.tabCustomization") var customization = TabViewCustomization()
	@StateObject private var _tabSelection = BSTabSelection.shared
	@Environment(\.horizontalSizeClass) private var horizontalSizeClass
	private static let sidebarTint = BSAppearancePalette.color(light: 0x6B6B6B, dark: 0x575757)

	private var tabTint: Color {
		// UIKit can use this tint as the selected row's solid fill, including
		// during material changes. Primary white can hide the white symbol.
		if #available(iOS 26.0, *), UIDevice.current.userInterfaceIdiom == .pad,
		   horizontalSizeClass == .regular {
			return Self.sidebarTint
		}
		return .primary
	}

	init() {
		// iOS 18 through 25 draw this bar with UIKit appearances exactly as the
		// pre-18 bar does, so the level's material reaches both. It no-ops on
		// 26 and up, where an appearance object would replace the system's
		// glass with flat colours.
		BSSurfaceTabBar.apply()
	}

	var body: some View {
		TabView(selection: $_tabSelection.selection) {
			ForEach(TabEnum.defaultTabs, id: \.self) { tab in
				if UIDevice.current.userInterfaceIdiom == .pad {
					// An accessibility label on a symbol does not supply a sidebar title.
					Tab(tab.title, systemImage: tab.icon, value: tab) {
						TabEnum.view(for: tab)
					}
				} else {
					Tab(value: tab) {
						TabEnum.view(for: tab)
					} label: {
						Image(systemName: tab.icon)
							.accessibilityLabel(tab.title)
					}
				}
			}
		}
		.tint(tabTint)
		.tabViewStyle(.sidebarAdaptable)
		.tabViewCustomization($customization)
		.onChange(of: _tabSelection.selection) { _ in BSHaptics.tap() }
	}
}
