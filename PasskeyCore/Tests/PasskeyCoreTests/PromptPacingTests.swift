import Testing
@testable import PasskeyCore

@Suite(.timeLimit(.minutes(1)))
struct PromptPacingTests {
	private actor Turns {
		private(set) var begun = 0
		private(set) var givenUp = 0
		private(set) var mostOpen = 0
		private var open = 0

		@discardableResult func begin(_ pacing: PromptPacing) async -> PromptPacing.Prompt? {
			guard let prompt = await pacing.begin() else {
				givenUp += 1
				return nil
			}
			begun += 1
			open += 1
			mostOpen = max(mostOpen, open)
			return prompt
		}

		func beginAndEnd(_ pacing: PromptPacing) async {
			guard let prompt = await begin(pacing) else { return }
			try? await Task.sleep(for: .milliseconds(1))
			open -= 1
			prompt.refuse()
		}
	}

	fileprivate static let registration = ApprovalRequest.register(site: "example.com", account: nil, isReplacement: false)
	private static let never = Duration.seconds(3600)
	private static let moment = Duration.milliseconds(200)

	@Test(arguments: [
		(registration, .approved(MockVerification())),
		(registration, .denied),
		(registration, .timedOut),
		(.select, .denied),
		(.select, .timedOut),
	] as [(ApprovalRequest, ApprovalResult<MockVerification>)])
	func pausesAfterEveryPrompt(request: ApprovalRequest, result: ApprovalResult<MockVerification>) async throws {
		let pacing = PromptPacing(pause: Self.moment)
		let prompt = try #require(await pacing.begin())
		let ended = ContinuousClock.now
		prompt.end(request, result)
		#expect(await pacing.begin() != nil)
		#expect(ContinuousClock.now - ended >= Self.moment)
	}

	@Test func pausesForOneSecondByDefault() async throws {
		let pacing = PromptPacing()
		let prompt = try #require(await pacing.begin())
		let ended = ContinuousClock.now
		prompt.end(Self.registration, .approved(MockVerification()))
		#expect(await pacing.begin() != nil)
		#expect(ContinuousClock.now - ended >= .seconds(1))
	}

	@Test func startsRightAfterApprovedSelection() async throws {
		let pacing = PromptPacing()
		try #require(await pacing.begin()).refuse()
		let selection = try #require(await pacing.begin())
		let dialog = selection.openDialog()
		let ended = ContinuousClock.now
		selection.end(.select, .approved(MockVerification()))
		dialog.close()
		#expect(await pacing.begin() != nil)
		#expect(ContinuousClock.now - ended < .seconds(1))
	}

	@Test func pausesAgainAfterThePromptThatFollowsASelection() async throws {
		let pacing = PromptPacing(pause: Self.moment)
		try #require(await pacing.begin()).end(.select, .approved(MockVerification()))
		let following = try #require(await pacing.begin())
		let ended = ContinuousClock.now
		following.refuse()
		#expect(await pacing.begin() != nil)
		#expect(ContinuousClock.now - ended >= Self.moment)
	}

	@Test func waitsForTheDialogOfAnEndedRequest() async throws {
		let pacing = PromptPacing(pause: Self.moment)
		let turns = Turns()
		let prompt = try #require(await pacing.begin())
		let dialog = prompt.openDialog()
		prompt.refuse()
		Task { await turns.begin(pacing) }
		try await Task.sleep(for: Self.moment * 2)
		#expect(await turns.begun == 0)
		let closed = ContinuousClock.now
		dialog.close()
		#expect(await eventually { await turns.begun == 1 })
		#expect(ContinuousClock.now - closed >= Self.moment)
	}

	@Test func keepsThePromptBetweenTwoDialogs() async throws {
		let pacing = PromptPacing(pause: .zero)
		let turns = Turns()
		let prompt = try #require(await pacing.begin())
		prompt.openDialog().close()
		Task { await turns.begin(pacing) }
		try await Task.sleep(for: Self.moment)
		#expect(await turns.begun == 0)
		prompt.refuse()
		#expect(await eventually { await turns.begun == 1 })
	}

	@Test func lateReplyDoesNotEndTheNextPrompt() async throws {
		let pacing = PromptPacing(pause: .zero)
		let turns = Turns()
		let first = try #require(await pacing.begin())
		let dialog = first.openDialog()
		dialog.close()
		first.refuse()
		let second = try #require(await pacing.begin())
		dialog.close()
		first.refuse()
		Task { await turns.begin(pacing) }
		try await Task.sleep(for: Self.moment)
		#expect(await turns.begun == 0)
		second.refuse()
		#expect(await eventually { await turns.begun == 1 })
	}

	@Test func lateReplyDoesNotRestartThePause() async throws {
		let pacing = PromptPacing()
		let prompt = try #require(await pacing.begin())
		let dialog = prompt.openDialog()
		dialog.close()
		prompt.refuse()
		try await Task.sleep(for: .seconds(1))
		let late = ContinuousClock.now
		dialog.close()
		#expect(await pacing.begin() != nil)
		#expect(ContinuousClock.now - late < .seconds(1))
	}

	@Test func cancelledTaskGetsNoPrompt() async {
		let turns = Turns()
		await Task {
			withUnsafeCurrentTask { $0?.cancel() }
			await turns.begin(PromptPacing())
		}.value
		#expect(await turns.givenUp == 1)
	}

	@Test func waitingOutlivesTheCancellationOfAnother() async throws {
		for _ in 0..<8 {
			let pacing = PromptPacing(pause: .milliseconds(20))
			let turns = Turns()
			let prompt = try #require(await pacing.begin())
			let other = Task { await Turns().beginAndEnd(pacing) }
			Task { await turns.beginAndEnd(pacing) }
			try await Task.sleep(for: .milliseconds(20))
			prompt.refuse()
			other.cancel()
			try #require(await eventually { await turns.begun == 1 })
		}
	}

	@Test func waitingForAnOpenPromptCanBeCancelled() async throws {
		let pacing = PromptPacing(pause: .zero)
		let turns = Turns()
		let prompt = try #require(await pacing.begin())
		let waiting = Task { await turns.begin(pacing) }
		try await Task.sleep(for: Self.moment)
		waiting.cancel()
		#expect(await eventually { await turns.givenUp == 1 })
		prompt.refuse()
		#expect(await pacing.begin() != nil)
	}

	@Test func waitingForThePauseCanBeCancelled() async throws {
		let pacing = PromptPacing(pause: Self.never)
		let turns = Turns()
		try #require(await pacing.begin()).refuse()
		let waiting = Task { await turns.begin(pacing) }
		try await Task.sleep(for: Self.moment)
		waiting.cancel()
		#expect(await eventually { await turns.givenUp == 1 })
	}

	@Test func neverOverlapsPromptsOfManyRequests() async {
		let pacing = PromptPacing(pause: .milliseconds(1))
		let turns = Turns()
		await withTaskGroup { group in
			for index in 0..<20 {
				group.addTask { await turns.beginAndEnd(pacing) }
				group.addTask {
					await withTaskGroup { cancelled in
						cancelled.addTask { await turns.beginAndEnd(pacing) }
						try? await Task.sleep(for: .milliseconds(index))
						cancelled.cancelAll()
					}
				}
			}
		}
		#expect(await turns.begun >= 20)
		#expect(await turns.mostOpen == 1)
	}
}

private extension PromptPacing.Prompt {
	func refuse() {
		end(PromptPacingTests.registration, ApprovalResult<MockVerification>.denied)
	}
}
