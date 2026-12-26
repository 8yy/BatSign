//
//  SourceNewsView.swift
//  BatSign
//
//  Created by samara on 3.05.2025.
//

import SwiftUI
import AltSourceKit

// MARK: - View
struct SourceNewsView: View {
	@State var isLoading = true
	
	@State private var _selectedNewsPresenting: ASRepository.News?
	
	@Namespace private var _namespace
	
	var news: [ASRepository.News]?
	
	// MARK: Body
	var body: some View {
		VStack {
			if
				let news,
				!news.isEmpty
			{
				ScrollView(.horizontal, showsIndicators: false) {
					LazyHStack(spacing: 10) {
					ForEach(news.reversed(), id: \.id) { new in
						Button {
							BSHaptics.tap()
							_selectedNewsPresenting = new
						} label: {
							SourceNewsCardView(new: new)
								.compatMatchedTransitionSource(id: new.id, ns: _namespace)
						}
						.buttonStyle(.plain)
					}
					}
					.padding(.horizontal, 16)
				}
				.frame(height: 160)
				.opacity(isLoading ? 0 : 1)
				.transition(.opacity)
			}
		}
		// One height for the carousel and the card inside it. The outer shell was
		// 150 against a 160 pt card, so the last ten points of every headline were
		// clipped by the container that was supposed to be holding it.
		.frame(height: (news?.isEmpty == false) ? 160 : 0)
			.onAppear {
				if news?.isEmpty == false {
					_load()
				}
			}
			.onChange(of: news?.isEmpty) { isEmpty in
				// The feed can arrive after this zero-height view has appeared;
				// reveal the carousel when its data becomes available as well.
				if isEmpty == false { _load() }
			}
		.fullScreenCover(item: $_selectedNewsPresenting) { new in
			SourceNewsCardInfoView(new: new)
				.compatNavigationTransition(id: new.id, ns: _namespace)
		}
	}
	
	private func _load() {
		guard isLoading else { return }
		withAnimation(.easeIn(duration: 0.3)) {
			isLoading = false
		}
	}
}
