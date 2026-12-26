//
//  ActivityView.swift
//  BatSign
//
//  Persistent history, shared with the main Activity screen.
//

import SwiftUI

struct ActivityView: View {
	@StateObject private var log = ActivityLog.shared

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: WSSpacing.xl) {
				Text("Downloads, installs, and renewals.")
					.font(.subheadline)
					.foregroundStyle(.secondary)
				if log.entries.isEmpty {
					WSEmptyState(
						icon: "clock.arrow.circlepath",
						title: .localized("No Activity Yet"),
						message: .localized("Downloads, install requests, and renewals will appear here.")
					)
					.padding(.top, WSSpacing.xxl)
				} else {
					BSActivityTimeline(entries: log.entries)
				}
			}
			.padding(.horizontal, WSSpacing.screenPadding)
			.padding(.top, WSSpacing.xs)
			.padding(.bottom, WSSpacing.xxl)
		}
		.bsScreen()
		.scrollIndicators(.hidden)
		.navigationTitle(.localized("Activity"))
	}
}

struct BSActivityTimeline: View {
	let entries: [ActivityEntry]

	var body: some View {
		LazyVStack(spacing: 0) {
			ForEach(entries) { entry in
				_row(entry)
				if entry.id != entries.last?.id {
					Rectangle()
						.fill(BS.strokeSoft.opacity(0.5))
						.frame(height: 0.5)
						.padding(.leading, 52)
				}
			}
		}
	}

	private func _row(_ entry: ActivityEntry) -> some View {
		HStack(alignment: .top, spacing: WSSpacing.md) {
			Image(systemName: entry.kind.symbol)
				.font(.system(size: 18, weight: .regular))
				.foregroundStyle(_color(for: entry.kind))
				.frame(width: 40, height: 40)
				.background(BS.cardFill, in: RoundedRectangle(cornerRadius: BS.radiusSmall, style: .continuous))
				.accessibilityHidden(true)

			VStack(alignment: .leading, spacing: WSSpacing.xs) {
				Text(verbatim: entry.app)
					.font(.subheadline.weight(.semibold))
					.fixedSize(horizontal: false, vertical: true)
				Text(verbatim: entry.kind.title)
					.font(.footnote)
					.foregroundStyle(_color(for: entry.kind))
				if let detail = entry.detail {
					Text(verbatim: detail)
						.font(.footnote)
						.foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
				}
				Text(entry.date, format: .relative(presentation: .named))
					.font(.caption)
					.foregroundStyle(.secondary)
			}
			Spacer(minLength: 0)
		}
		.padding(.vertical, WSSpacing.lg)
		.frame(maxWidth: .infinity, alignment: .leading)
		.contentShape(Rectangle())
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(Text(verbatim: "\(entry.kind.title) \(entry.app)"))
		.accessibilityValue(Text(verbatim: _accessibilityValue(for: entry)))
	}

	private func _color(for kind: ActivityEntry.Kind) -> Color {
		switch kind {
		case .failed: return BS.danger
		case .installed, .updated: return BS.success
		case .checked, .downloaded, .renewed, .installRequested, .installDeferred, .installUnconfirmed: return .secondary
		}
	}

	private func _accessibilityValue(for entry: ActivityEntry) -> String {
		var parts: [String] = [entry.date.formatted(.relative(presentation: .named))]
		if let detail = entry.detail {
			parts.append(detail)
		}
		return parts.joined(separator: ", ")
	}
}
