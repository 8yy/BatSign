//
//  VariedTabbarView.swift
//  BatSign
//
//  One bar, two implementations, picked by what the OS draws. Below iOS 18
//  there is no `Tab` value API and no role-based search lens, so `TabbarView`
//  builds the bar out of `.tabItem`s; from 18 up, `ExtendedTabbarView` declares
//  the same four destinations plus the search role and lets the platform lift
//  the lens out of the bar on its own.
//
//  Both bars bind to the same `BSTabSelection`, wear the same `BS.tabTint`,
//  fire the same haptic, and hand the same UIKit appearance to the systems that
//  draw the bar with one — so a user who has never seen the other
//  implementation cannot tell they are different code.
//

import SwiftUI

struct VariedTabbarView: View {
	init() {}

	var body: some View {
		if #available(iOS 18, *) {
			ExtendedTabbarView()
		} else {
			TabbarView()
		}
	}
}
