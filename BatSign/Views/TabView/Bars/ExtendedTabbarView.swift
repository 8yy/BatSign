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
//  Selection is type, not colour — `BS.tabTint` is `.primary` by design, and
//  the bar marks where you are with the system's filled glyph and heavier
//  label rather than with a blue tint. A tint set on the `TabView` reaches the
//  bar, and it reaches every screen behind the bar too, so each destination
//  restores the app's own accent for its own subtree — toggles, pickers,
//  progress rings, the sheets those screens present, all of it stays exactly
//  as it was, and only the bar is neutral.
//
//  The bar's surface: on 26+ the system's floating Liquid Glass is the real
//  surface and is left alone. On 18–25 this bar is still drawn by UIKit, so
//  `BSSurfaceTabBar.apply()` hands it the chosen glass level's material and
//  fill, the rim hairline, and an opaque fallback under Reduce Transparency —
//  the same call `TabbarView` makes, because it is the same bar.
//

import SwiftUI

@available(iOS 18, *)
struct ExtendedTabbarView: View {
	@Environment(\.horizontalSizeClass) var horizontalSizeClass
	@AppStorage("BatSign.tabCustomization") var customization = TabViewCustomization()
	@StateObject private var _tabSelection = BSTabSelection.shared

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
				Tab(value: tab) {
					TabEnum.view(for: tab)
				} label: {
					Image(systemName: tab.icon)
						.accessibilityLabel(tab.title)
				}
			}
		}
		.tint(Color.primary)
		.tabViewStyle(.sidebarAdaptable)
		.tabViewCustomization($customization)
		.onChange(of: _tabSelection.selection) { _ in BSHaptics.tap() }
	}
}
