import LocalAuthentication
import os
import PasskeyCore
import Security

struct SystemDialogApproval: Approval {
	private enum Phase {
		case touch
		case password

		var timeout: Duration {
			switch self {
			case .touch: .seconds(30)
			case .password: .seconds(60)
			}
		}

		func canEvaluate(_ context: LAContext) -> Bool {
			switch self {
			case .touch: context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometricsOrCompanion, error: nil)
			case .password: context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
			}
		}

		func evaluate(_ context: LAContext, reason: String, reply: @escaping @Sendable (Bool, (any Error)?) -> Void) {
			switch self {
			case .touch:
				context.localizedFallbackTitle = String(localized: "Use Password…")
				context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometricsOrCompanion, localizedReason: reason, reply: reply)
			case .password:
				guard let passwordOnly = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .devicePasscode], nil) else {
					return reply(false, LAError(.notInteractive))
				}
				context.evaluateAccessControl(passwordOnly, operation: .useKeySign, localizedReason: reason, reply: reply)
			}
		}
	}

	private static let pacing = PromptPacing()
	private static let safeInvalidationDelay = Duration.milliseconds(300)
	private static let lostReplyDelay = Duration.seconds(2)
	private static let logger = Logger(subsystem: "dev.hloth.nativepasskey", category: "Approval")
	private static let signposter = OSSignposter(subsystem: "dev.hloth.nativepasskey", category: "Approval")

	func approve(_ request: ApprovalRequest) async -> ApprovalResult<AuthenticationContext> {
		guard let prompt = await Self.pacing.begin() else { return .denied }
		let result = await present(request, in: prompt)
		prompt.end(request, result)
		return result
	}

	private func present(_ request: ApprovalRequest, in prompt: PromptPacing.Prompt) async -> ApprovalResult<AuthenticationContext> {
		let verification = AuthenticationContext(context: LAContext())
		for phase in [Phase.touch, .password] {
			guard phase.canEvaluate(verification.context) else {
				Self.logger.notice("Skipping unavailable verification \(String(describing: phase), privacy: .public)")
				continue
			}
			if let result = await evaluate(verification, phase, reason: request.dialogText, in: prompt) {
				return result
			}
		}
		return .denied
	}

	private func evaluate(_ verification: AuthenticationContext, _ phase: Phase, reason: String, in prompt: PromptPacing.Prompt) async -> ApprovalResult<AuthenticationContext>? {
		guard !Task.isCancelled else { return .denied }
		let interval = Self.signposter.beginInterval("Verification")
		defer { Self.signposter.endInterval("Verification", interval) }

		let (outcomes, outcome) = AsyncStream.makeStream(of: ApprovalResult<AuthenticationContext>?.self)
		let dialog = prompt.openDialog()
		let started = ContinuousClock.now
		phase.evaluate(verification.context, reason: reason) { success, error in
			if let error {
				Self.logger.notice("Verification ended with \((error as NSError).code)")
			}
			switch (success, (error as? LAError)?.code) {
			case (true, _): outcome.yield(.approved(verification))
			case (_, .userCancel), (_, .appCancel), (_, .systemCancel): outcome.yield(.denied)
			default: outcome.yield(nil)
			}
			dialog.close()
		}
		let timer = Task {
			try await Task.sleep(for: phase.timeout)
			outcome.yield(.timedOut)
		}
		defer { timer.cancel() }

		for await first in outcomes {
			guard !Task.isCancelled else { break }
			if case .timedOut? = first {
				dismiss(verification, phase, dialog: dialog, started: started)
			}
			if case .approved? = first {
				verification.context.interactionNotAllowed = true
			}
			return first
		}
		dismiss(verification, phase, dialog: dialog, started: started)
		return .denied
	}

	private func dismiss(_ verification: AuthenticationContext, _ phase: Phase, dialog: PromptPacing.Dialog, started: ContinuousClock.Instant) {
		guard phase == .touch else { return }
		Task.detached {
			try? await Task.sleep(until: started + Self.safeInvalidationDelay)
			verification.invalidate()
			try? await Task.sleep(for: Self.lostReplyDelay)
			dialog.close()
		}
	}
}
