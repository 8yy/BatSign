//
//  TabbarView.swift
//  BatSign
//
//  The pre-iOS-18 implementation of the reference three-tab bar: Sources,
//  Apps, Settings.
//
//  Selection is type, not colour: `BS.tabTint` is `.primary` by design, and the
//  bar marks where you are with the system's own glyph-weight change (the
//  filled symbol and the heavier label) rather than with a blue tint. Accent
//  belongs to the selected-state details the screens themselves draw, the
//  GET/Sign pill and progress — never to the bar's chrome. The storefront's GET
//  is untouched: it paints `BSStore.blue` itself, which is the one place blue
//  means something.
//
//  The bar's *surface* is where the user's glass level shows: on these systems
//  the bar is a UIKit appearance, so `BSSurfaceTabBar.apply()` hands it the
//  chosen level's material and fill, the rim hairline, and an opaque fallback
//  when Reduce Transparency is on. It is called from `init` rather than from
//  an appearance block in the App, because the appearance has to exist before
//  the bar first draws.
//

import SwiftUI
import UIKit

struct TabbarView: View {
	@StateObject private var selectedTab = BSTabSelection.shared

	init() {
		// Below iOS 26 the bar is drawn by UIKit appearances, so the iOS 27
		// glass recipe — the level's material and fill — is handed to it here.
		// On 26+ the system's floating glass bar is already the real surface,
		// and an appearance object would replace the glass with flat colours,
		// so it is deliberately not touched there.
		BSSurfaceTabBar.apply()
	}

	var body: some View {
		TabView(selection: $selectedTab.selection) {
			ForEach(TabEnum.defaultTabs, id: \.self) { tab in
				TabEnum.view(for: tab)
					.tabItem {
						if UIDevice.current.userInterfaceIdiom == .pad {
							Label(tab.title, systemImage: tab.icon)
						} else {
							Image(systemName: tab.icon).accessibilityLabel(tab.title)
						}
					}
					.tag(tab)
			}
		}
		.tint(Color.primary)
		.onChange(of: selectedTab.selection) { _ in BSHaptics.tap() }
	}
}
