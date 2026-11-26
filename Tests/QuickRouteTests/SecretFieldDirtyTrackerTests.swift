import QuickRouteCore
import Testing

@Suite("SecretFieldDirtyTracker & Settings Credential Dirty State Tests")
struct SecretFieldDirtyTrackerTests {
    @Test("TC-UI-10: Single field baseline sync prevents false dirty on initial load and re-entry")
    func singleFieldLifecycle() {
        // 1) Empty Keychain on init
        var tracker = SecretFieldDirtyTracker(savedValue: "")
        #expect(!tracker.isDirty(currentValue: ""))
        #expect(!tracker.isDirty(currentValue: "   \n "))

        // 2) Simulated .onAppear Keychain backfill with existing secret -> not dirty
        tracker.markSaved("test-flomo-webhook-placeholder")
        #expect(!tracker.isDirty(currentValue: "test-flomo-webhook-placeholder"))
        #expect(!tracker.isDirty(currentValue: "  test-flomo-webhook-placeholder \n"))

        // 3) Real modification -> dirty
        #expect(tracker.isDirty(currentValue: "test-flomo-webhook-updated"))

        // 4) Reverted back to original saved baseline -> dirty cleared
        #expect(!tracker.isDirty(currentValue: "test-flomo-webhook-placeholder"))

        // 5) Clearing saved secret -> dirty
        #expect(tracker.isDirty(currentValue: ""))

        // 6) Saving new value resets baseline and re-entering page stays clean
        tracker.markSaved("  test-flomo-webhook-updated  ")
        #expect(tracker.savedBaseline == "test-flomo-webhook-updated")
        #expect(!tracker.isDirty(currentValue: "test-flomo-webhook-updated"))

        let reenteredTracker = SecretFieldDirtyTracker(savedValue: "test-flomo-webhook-updated")
        #expect(!reenteredTracker.isDirty(currentValue: "test-flomo-webhook-updated"))
    }

    @Test("TC-UI-10: X Buffer & Typefully modes track mode-scoped dirty state cleanly across load, edit, revert, save, and re-entry")
    func xCredentialDirtyStateLifecycle() {
        let initialBuffer = "buffer-key-placeholder"
        let initialTypefully = "typefully-key-placeholder"

        // Entering Buffer page with saved Keychain values does not mark dirty
        var state = XCredentialDirtyState(
            savedTypefullyKey: initialTypefully,
            savedBufferKey: initialBuffer
        )
        #expect(!state.isBufferDirty(currentValue: initialBuffer))
        #expect(!state.isTypefullyDirty(currentValue: initialTypefully))
        #expect(!state.hasUnsavedSecretEdits(mode: .bufferAPI, typefullyKey: initialTypefully, bufferKey: initialBuffer))
        #expect(!state.hasUnsavedSecretEdits(mode: .typefullyAPI, typefullyKey: initialTypefully, bufferKey: initialBuffer))
        #expect(!state.hasUnsavedSecretEdits(mode: .webIntent, typefullyKey: initialTypefully, bufferKey: initialBuffer))
        #expect(!state.hasUnsavedSecretEdits(mode: .oauth2PKCE, typefullyKey: initialTypefully, bufferKey: initialBuffer))

        // Simulated .onAppear refresh with same saved secrets remains clean
        state.syncFromKeychain(typefullyKey: initialTypefully, bufferKey: initialBuffer)
        #expect(!state.hasUnsavedSecretEdits(mode: .bufferAPI, typefullyKey: initialTypefully, bufferKey: initialBuffer))

        // Editing Buffer key marks only .bufferAPI dirty
        let editedBuffer = "buffer-key-updated"
        #expect(state.isBufferDirty(currentValue: editedBuffer))
        #expect(state.hasUnsavedSecretEdits(mode: .bufferAPI, typefullyKey: initialTypefully, bufferKey: editedBuffer))
        #expect(!state.hasUnsavedSecretEdits(mode: .typefullyAPI, typefullyKey: initialTypefully, bufferKey: editedBuffer))
        #expect(!state.hasUnsavedSecretEdits(mode: .webIntent, typefullyKey: initialTypefully, bufferKey: editedBuffer))
        #expect(!state.hasUnsavedSecretEdits(mode: .oauth2PKCE, typefullyKey: initialTypefully, bufferKey: editedBuffer))

        // Reverting Buffer key back to saved baseline clears dirty state
        #expect(!state.hasUnsavedSecretEdits(mode: .bufferAPI, typefullyKey: initialTypefully, bufferKey: initialBuffer))

        // Saving Buffer key advances baseline and clears dirty state
        state.markBufferSaved(editedBuffer)
        #expect(!state.isBufferDirty(currentValue: editedBuffer))
        #expect(!state.hasUnsavedSecretEdits(mode: .bufferAPI, typefullyKey: initialTypefully, bufferKey: editedBuffer))

        // Switching away and returning to Buffer page with newly saved key stays clean
        var reenteredState = XCredentialDirtyState(
            savedTypefullyKey: initialTypefully,
            savedBufferKey: editedBuffer
        )
        reenteredState.syncFromKeychain(typefullyKey: initialTypefully, bufferKey: editedBuffer)
        #expect(!reenteredState.hasUnsavedSecretEdits(mode: .bufferAPI, typefullyKey: initialTypefully, bufferKey: editedBuffer))

        // Typefully edit, revert, and save behave symmetrically
        let editedTypefully = "typefully-key-updated"
        #expect(reenteredState.hasUnsavedSecretEdits(mode: .typefullyAPI, typefullyKey: editedTypefully, bufferKey: editedBuffer))
        #expect(!reenteredState.hasUnsavedSecretEdits(mode: .bufferAPI, typefullyKey: editedTypefully, bufferKey: editedBuffer))
        #expect(!reenteredState.hasUnsavedSecretEdits(mode: .typefullyAPI, typefullyKey: initialTypefully, bufferKey: editedBuffer))
        reenteredState.markTypefullySaved(editedTypefully)
        #expect(!reenteredState.hasUnsavedSecretEdits(mode: .typefullyAPI, typefullyKey: editedTypefully, bufferKey: editedBuffer))
    }

    @Test("TC-UI-10: R2 media hosting dual-credential dirty tracking requires both fields to match saved baselines to clear")
    func mediaHostingCredentialDirtyStateLifecycle() {
        var state = MediaHostingSecretDirtyState(
            savedAccessKeyID: "r2-access-key-placeholder",
            savedSecretAccessKey: "r2-secret-key-placeholder"
        )
        #expect(!state.hasUnsavedSecretEdits(
            accessKeyID: "r2-access-key-placeholder",
            secretAccessKey: "r2-secret-key-placeholder"
        ))

        // Modify first field -> dirty
        #expect(state.hasUnsavedSecretEdits(
            accessKeyID: "r2-access-key-edited",
            secretAccessKey: "r2-secret-key-placeholder"
        ))

        // Modify second field -> dirty
        #expect(state.hasUnsavedSecretEdits(
            accessKeyID: "r2-access-key-placeholder",
            secretAccessKey: "r2-secret-key-edited"
        ))

        // Revert both -> clean
        #expect(!state.hasUnsavedSecretEdits(
            accessKeyID: "r2-access-key-placeholder",
            secretAccessKey: "r2-secret-key-placeholder"
        ))

        // Save both -> baseline updated and clean
        state.markSaved(
            accessKeyID: "r2-access-key-edited",
            secretAccessKey: "r2-secret-key-edited"
        )
        #expect(!state.hasUnsavedSecretEdits(
            accessKeyID: "r2-access-key-edited",
            secretAccessKey: "r2-secret-key-edited"
        ))
    }
}
