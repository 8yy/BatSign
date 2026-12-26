//
//  InstallProgressView.swift
//  BatSign
//
//  Created by samara on 23.04.2025.
//

import SwiftUI

// MARK: - View
/// The install hand-off's own progress mark: the app's icon, the fraction
/// already transferred drawn over it, and the arc around it.
///
/// Everything drawn here is a token — `BS.accent` for the arc, `BS.iconRadius`
/// for the tile — including the ring that masks the icon. That mask is the one
/// place a colour is picked purely for its alpha: only the stroke's coverage
/// survives `mask(_:)`, so the accent stands in for "opaque" and no bare
/// literal is painted where no colour is ever seen.
///
/// The pulse is skipped outright under reduce-motion: the arc still moves,
/// because it reports real state, while the decorative breath does not.
struct InstallProgressView: View {
	@Environment(\.accessibilityReduceMotion) private var _reduceMotion
	@State private var _isPulsing = false
	
	var app: AppInfoPresentable
	@ObservedObject var viewModel: InstallerStatusViewModel
	
	var body: some View {
		VStack(spacing: 12) {
			_appIcon()
				.scaleEffect(_isPulsing ? 0.85 : 0.81)
				.animation(_reduceMotion ? nil : .easeInOut(duration: 1.0).repeatForever(autoreverses: true), value: _isPulsing)
				.onAppear {
					_isPulsing = true
				}
		}
		.accessibilityElement(children: .combine)
		.accessibilityLabel(Text(viewModel.statusLabel))
		.accessibilityValue(Text("\(Int(min(1.0, max(0.0, viewModel.overallProgress)) * 100))%"))
	}
	
	@ViewBuilder
	private func _appIcon() -> some View {
		ZStack {
			BSAppIconView(app: app)
				.opacity(0.3)
				.frame(width: 58, height: 58)
				.clipShape(RoundedRectangle(cornerRadius: BS.iconRadius(58), style: .continuous))
			
			BSAppIconView(app: app)
				.frame(width: 58, height: 58)
				.clipShape(RoundedRectangle(cornerRadius: BS.iconRadius(58), style: .continuous))
				.mask(
					ZStack {
						Circle().strokeBorder(BS.accent, lineWidth: 4.5)
						PieShape(progress: viewModel.overallProgress)
							.scaleEffect(viewModel.isCompleted ? 2.2 : 1)
							.animation(.smooth, value: viewModel.isCompleted)
					}
				)
				.animation(.smooth, value: viewModel.overallProgress)

			Circle()
				.trim(from: 0, to: viewModel.overallProgress)
				.stroke(BS.accent, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
				.rotationEffect(.degrees(-90))
				.frame(width: 72, height: 72)
				.animation(.smooth, value: viewModel.overallProgress)
				.accessibilityHidden(true)
		}
	}
	
	struct PieShape: Shape {
		var progress: Double
		
		func path(in rect: CGRect) -> Path {
			var path = Path()
			let center = CGPoint(x: rect.midX, y: rect.midY)
			let radius = min(rect.width, rect.height) / 2
			let startAngle = Angle(degrees: -90)
			let endAngle = Angle(degrees: -90 + progress * 360)
			
			path.move(to: center)
			path.addArc(center: center, radius: radius, startAngle: startAngle, endAngle: endAngle, clockwise: false)
			path.closeSubpath()
			
			return path
		}
		
		var animatableData: Double {
			get { progress }
			set { progress = newValue }
		}
	}
}
