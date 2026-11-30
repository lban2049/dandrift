import QuickRouteCore
import Security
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

    @Test("TC-UI-11: OnDemandSecretFieldState protects unloaded and failed credentials from false dirty or onDisappear wipe")
    func onDemandSecretFieldStateLifecycle() {
        // 1) Initialized unloaded -> clean and must NOT persist empty value onDisappear
        var field = OnDemandSecretFieldState()
        #expect(field.loadState == .unloaded)
        #expect(!field.isDirty(currentValue: ""))
        #expect(!field.shouldPersist(currentValue: ""))

        // 2) Typing new secret while unloaded marks dirty and allows save; clearing back to empty restores clean & blocks wipe
        #expect(field.isDirty(currentValue: "new-webhook"))
        #expect(field.shouldPersist(currentValue: "new-webhook"))
        #expect(!field.isDirty(currentValue: "  \n "))
        #expect(!field.shouldPersist(currentValue: ""))

        // 3) Cache miss (.notCached) leaves field unloaded; cache hit populates baseline cleanly
        #expect(field.applyCacheLookup(.notCached) == nil)
        #expect(field.loadState == .unloaded)
        #expect(field.applyCacheLookup(.hit("saved-webhook")) == "saved-webhook")
        #expect(field.loadState == .loaded(baseline: "saved-webhook"))
        #expect(!field.isDirty(currentValue: "saved-webhook"))
        #expect(!field.shouldPersist(currentValue: "saved-webhook"))

        // 4) Explicitly clearing a loaded secret marks dirty and permits deletion
        #expect(field.isDirty(currentValue: ""))
        #expect(field.shouldPersist(currentValue: ""))

        // 5) Authorization failure enters .loadFailed -> never dirty and never overwrites Keychain onDisappear
        var failedField = OnDemandSecretFieldState()
        #expect(failedField.applyLoadResult(.failed(.unexpectedStatus(errSecUserCanceled))) == nil)
        #expect(failedField.loadState == .loadFailed(.unexpectedStatus(errSecUserCanceled)))
        #expect(!failedField.isDirty(currentValue: ""))
        #expect(!failedField.shouldPersist(currentValue: ""))

        // Recovery via successful load resets baseline cleanly
        #expect(failedField.applyLoadResult(.found("recovered-secret")) == "recovered-secret")
        #expect(failedField.loadState == .loaded(baseline: "recovered-secret"))
        #expect(!failedField.isDirty(currentValue: "recovered-secret"))
    }

    @Test("TC-UI-11: OnDemandXCredentialState & OnDemandMediaHostingCredentialState isolate modes and protect untouched secrets")
    func onDemandXAndMediaHostingStates() {
        var xState = OnDemandXCredentialState()
        // Buffer mode active, cache only checked for Buffer -> Typefully & OAuth remain .unloaded
        _ = xState.buffer.applyCacheLookup(.hit("buffer-saved"))
        #expect(xState.typefully.loadState == .unloaded)
        #expect(xState.oauthStatus == .unloaded)
        #expect(!xState.hasUnsavedSecretEdits(mode: .bufferAPI, typefullyKey: "", bufferKey: "buffer-saved"))
        #expect(!xState.shouldPersistTypefully(currentValue: ""))
        #expect(!xState.shouldPersistBuffer(currentValue: "buffer-saved"))

        // Editing Buffer only marks bufferAPI dirty and only persists Buffer
        #expect(xState.hasUnsavedSecretEdits(mode: .bufferAPI, typefullyKey: "", bufferKey: "buffer-edited"))
        #expect(!xState.hasUnsavedSecretEdits(mode: .typefullyAPI, typefullyKey: "", bufferKey: "buffer-edited"))
        #expect(xState.shouldPersistBuffer(currentValue: "buffer-edited"))
        #expect(!xState.shouldPersistTypefully(currentValue: ""))

        // Media hosting: only accessKeyID edited while secretAccessKey is unloaded -> secretAccessKey must NOT be overwritten
        var mediaState = OnDemandMediaHostingCredentialState()
        #expect(!mediaState.hasUnsavedSecretEdits(accessKeyID: "", secretAccessKey: ""))
        #expect(mediaState.hasUnsavedSecretEdits(accessKeyID: "new-ak", secretAccessKey: ""))
        #expect(mediaState.shouldPersistAccessKeyID(currentValue: "new-ak"))
        #expect(!mediaState.shouldPersistSecretAccessKey(currentValue: ""))

        mediaState.markSaved(accessKeyID: "new-ak", secretAccessKey: nil)
        #expect(mediaState.accessKeyID.loadState == .loaded(baseline: "new-ak"))
        #expect(mediaState.secretAccessKey.loadState == .unloaded)
        #expect(!mediaState.hasUnsavedSecretEdits(accessKeyID: "new-ak", secretAccessKey: ""))
    }

    @Test("TC-JIKE-11: OnDemandJikeCredentialState tracks session status, protects failed reads, and syncs QR login/clear")
    func onDemandJikeCredentialStateLifecycle() {
        var jikeState = OnDemandJikeCredentialState()
        #expect(jikeState.hasSessionCredentials == nil)
        #expect(!jikeState.hasUnsavedManualTokenEdits(accessToken: "", refreshToken: ""))
        #expect(!jikeState.shouldPersistAccessToken(currentValue: ""))
        #expect(!jikeState.shouldPersistRefreshToken(currentValue: ""))

        // Cache miss keeps state unloaded
        #expect(jikeState.applyAccessTokenCacheLookup(.notCached) == nil)
        #expect(jikeState.hasSessionCredentials == nil)

        // Authorization failure protects existing Keychain tokens
        #expect(jikeState.applyAccessTokenLoadResult(.failed(.unexpectedStatus(errSecUserCanceled))) == nil)
        #expect(jikeState.hasSessionCredentials == nil)
        #expect(!jikeState.shouldPersistAccessToken(currentValue: ""))

        // Typing manual draft while unloaded/failed marks dirty; clearing reverts clean
        #expect(jikeState.hasUnsavedManualTokenEdits(accessToken: "example-access-token", refreshToken: ""))
        #expect(jikeState.shouldPersistAccessToken(currentValue: "example-access-token"))
        #expect(!jikeState.hasUnsavedManualTokenEdits(accessToken: "  ", refreshToken: ""))
        #expect(!jikeState.shouldPersistAccessToken(currentValue: ""))

        // QR login updates both access and refresh token baselines cleanly
        jikeState.markSessionAuthorized(
            accessToken: "example-access-token",
            refreshToken: "example-refresh-token"
        )
        #expect(jikeState.hasSessionCredentials == true)
        #expect(!jikeState.hasUnsavedManualTokenEdits(
            accessToken: "example-access-token",
            refreshToken: "example-refresh-token"
        ))

        // Clearing session sets both baselines to empty
        jikeState.markSessionCleared()
        #expect(jikeState.hasSessionCredentials == false)
        #expect(!jikeState.hasUnsavedManualTokenEdits(accessToken: "", refreshToken: ""))
    }
}
