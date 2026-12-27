//
//  WSLockView.swift
//  BatSign
//
//  The biometric lock screen — the one screen that is allowed to stop the
//  whole app, so it is also the one that has to be right the moment it lands.
//
//  It reads as glass the way the rest of the shell does: the unlock disc and
//  the unlock pill are real `BSSurface` glass, so the transparency slider the
//  user set in Appearance reaches this screen too, and Reduce Transparency
//  turns both into the opaque grouped-cell surface with the same hairline.
//
//  The *ground* is deliberately not glass. A lock screen over a see-through
//  material shows a blur of whatever was on it — the Library, a certificate, a
//  file name — which is exactly the information the lock exists to withhold, so
//  the ground is `BS.screen`, flat and opaque, edge to edge.
//
//  Auth is unchanged: `LAContext`, `.deviceOwnerAuthentication`, `onUnlock`
//  only on success. What is new is that the two outcomes are *reported* —
//  success lands a `.success()` haptic with the unlock, failure lands an
//  `.error()` haptic and a `BSAlertRow` saying so, and a device that cannot
//  evaluate the policy at all now says that instead of sitting on a button that
//  does nothing.
//

import SwiftUI
import LocalAuthentication

// MARK: - Glass

/// A glass surface with Reduce Transparency honoured.
///
/// On 26 and up the system's own glass already honours the setting; below it
/// the hand-built recipe has to be swapped for the opaque fill and the
/// hairline itself, or the "glass" is a blur the user asked not to have.
@ViewBuilder
private func _bsGlassSurface<Content: View>(
	cornerRadius: CGFloat,
	reduceTransparency: Bool,
	@ViewBuilder content: () -> Content
) -> some View {
	if reduceTransparency {
		content()
			.background(
				RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
					.fill(BS.cardFill)
			)
			.overlay(
				RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
					.strokeBorder(BS.strokeSoft.opacity(0.5), lineWidth: 0.5)
			)
	} else {
		content()
			.bsGlass(cornerRadius: cornerRadius)
	}
}

// MARK: - View

struct WSLockView: View {
	let onUnlock: () -> Void

	@Environment(\.accessibilityReduceMotion) private var _reduceMotion
	@Environment(\.accessibilityReduceTransparency) private var _reduceTransparency

	@State private var _isAuthenticating = false
	/// Set when the last attempt did not succeed, so the screen says why rather
	/// than sitting on a button that appears to do nothing.
	@State private var _failureMessage: String?
	@State private var _appeared = false

	var body: some View {
		ZStack {
			// Flat and opaque on purpose — see the file header.
			BS.screen
				.ignoresSafeArea()

			VStack(spacing: 0) {
				Spacer(minLength: 32)

				_disc
					.padding(.bottom, 24)
					.opacity(_appeared ? 1 : 0)
					.scaleEffect(_appeared || _reduceMotion ? 1 : 0.94)

				Text("BatSign Locked")
					.font(.title2.weight(.bold))
					.foregroundStyle(Color.primary)
					.multilineTextAlignment(.center)
					.accessibilityAddTraits(.isHeader)

				Text("Unlock to continue.")
					.font(.subheadline)
					.foregroundStyle(BSStore.secondary)
					.multilineTextAlignment(.center)
					.padding(.top, 6)

				if let _failureMessage {
					BSAlertRow(_failureMessage, tone: .error)
						.padding(.top, 18)
				}

				Spacer(minLength: 28)

				Button {
					_authenticate()
				} label: {
					HStack(spacing: 8) {
						Image(systemName: "faceid")
							.font(.system(size: 17, weight: .semibold))
							.accessibilityHidden(true)
						Text("Unlock")
					}
				}
				.buttonStyle(BSGlassButtonStyle())
				.disabled(_isAuthenticating)
				.opacity(_isAuthenticating ? 0.6 : 1)
				.accessibilityLabel(Text("Unlock BatSign"))
				.accessibilityHint(Text("Runs Face ID or the device passcode."))
				.padding(.bottom, 40)
			}
			.padding(.horizontal, 32)
		}
		// The whole screen as one element, so VoiceOver lands on the title and
		// not on a scatter of three independent labels.
		.accessibilityElement(children: .contain)
		.onAppear {
			withAnimation(_reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.86)) {
				_appeared = true
			}
			_authenticate()
		}
	}

	/// The lock itself, on glass: the same single surface the corner controls
	/// wear, cut as a circle and holding the glyph in the accent.
	private var _disc: some View {
		_bsGlassSurface(cornerRadius: 48, reduceTransparency: _reduceTransparency) {
			Image(systemName: "lock.shield.fill")
				.font(.system(size: 38, weight: .light))
				.foregroundStyle(BS.accentText)
				.frame(width: 96, height: 96)
		}
		.accessibilityHidden(true)
	}

	// MARK: Auth

	/// The one call. Same policy, same callback, same "unlock only on success"
	/// as it has always had — the difference is that both outcomes land a
	/// haptic and the failure is spoken.
	private func _authenticate() {
		guard !_isAuthenticating else { return }

		let context = LAContext()
		var error: NSError?
		guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
			// No passcode, no biometrics, or the policy is otherwise
			// unavailable. There is nothing to evaluate, so there is nothing
			// to unlock with — and the screen now says that rather than
			// leaving a dead button under the user's thumb.
			BSHaptics.error()
			_failureMessage = error?.localizedDescription
				?? "Face ID and the device passcode are unavailable on this device."
			return
		}

		_isAuthenticating = true
		_failureMessage = nil
		context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock BatSign") { success, error in
			DispatchQueue.main.async {
				_isAuthenticating = false
				if success {
					BSHaptics.success()
					onUnlock()
				} else {
					BSHaptics.error()
					// A cancel is the user changing their mind, not a failure —
					// it gets the haptic's silence and no red row.
					let nsError = error as NSError?
					if nsError?.code != LAError.userCancel.rawValue {
						_failureMessage = nsError?.localizedDescription
							?? "Face ID didn't match. Try again."
					}
				}
			}
		}
	}
}
