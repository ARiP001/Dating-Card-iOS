# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.



## Project

DatingCard is an iOS conversation-card game for two people: they choose topics they like and topics they hate, then take turns swiping question cards from the remaining topics. The project has two targets: the app `DatingCard` (`appldev.DatingCard`) and an App Clip `SelectPreferencesClip` (`appldev.DatingCard.Clip`), which the second person uses to send their preferences.

- SwiftUI + SwiftData, iOS deployment target 26.5. There are no test targets and no linter.
- Swift settings for both targets: `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`, approachable concurrency on.
- Both source folders are file-system-synchronized groups, so new files are added to their target automatically. The App Clip also compiles **some files from `DatingCard/`** (the `AppClip/Core/` session files, `Topics.swift`, `TopicModel.swift`, the `Shared/Extensions/*` design tokens, and a few `Shared/Components`). Xcode lists them as `membershipExceptions` in `project.pbxproj`. Anything those files reference must also build in the clip, which has no SwiftData models, `CardData`, etc.
- No third-party packages. The shared session backend is Cloud Firestore, called through its REST API with `URLSession` (deliberately no Firebase SDK: it would bloat the App Clip past its 15 MB limit).
- Code comments and user-facing error strings are a mix of English and Indonesian.

## Build

- `xcodebuild -project DatingCard.xcodeproj -scheme DatingCard -destination 'generic/platform=iOS' build` (or the Xcode `BuildProject` tool). The App Clip has its own scheme, `SelectPreferencesClip`.
- Commits loosely follow Conventional Commits (`feat(gameplay): …`, `fix: …`, `chore: …`).

## Data model

- `CardModel` (SwiftData): one question card, with `topicID`, `question`, and `isPicked`. `isPicked` means the card was swiped right and saved to History. It applies across all sessions, so it must not remove cards from new sessions.
- `SessionModel` (SwiftData): `selectedTopicIDs` is the final topic pool (the union of both people's liked topics minus every hated topic). `currentTopicIDs` holds the topics not yet finished; a topic is removed once its pack is played through. `pickedCards`, `lastTopicID`/`lastIndex` are the resume point, and `isContinue` is true while topics remain (Home and History use it to offer resuming).
- Topics are static, not persisted: `Topics.all` (`TopicModel` id + name, with groups by ID range). `Topics.iceBreaking` (id 0) is a pseudo-topic.
- Card content: `Shared/Data/Cards.swift` (`CardData.createAll()`, 5 prompts per topic) and `Shared/Data/IceBreakings.swift` (template cards resolved with a seed from session ID + topic ID, so they stay the same after resuming).
- Seeding: `ContentView.seedCards()` runs when onboarding finishes and again on each launch. It adds missing cards so every topic has 5, then sets `@AppStorage("hasFinishedOnboarding")`.

## App flow

1. `ContentView`: `OnboardingView` until onboarding is finished, then `MainTabView` (Home and Session/History tabs). Other screens switch tabs by writing `@AppStorage("requestedMainTab")` (`"home"` / `"history"`).
2. Home → `TopicSelectionSheet` chooses one of two ways to collect preferences:
   - **Alternating** (`TurnBased/`): both people pick on the same phone (`TurnBasedPreferencesView` → choose/hated views) → `WouldYouRatherView(topicIDs:)`.
   - **Individual** (`AppClip/`): `QRView` + `PreferencesAppClipViewModel` creates a Firestore document `sessions/<uuid>` with status `waiting` and shows a QR code for Apple's default App Clip link `https://appclip.apple.com/id?p=appldev.DatingCard.Clip&session=<uuid>` (no own domain; the link only works once the app is live on the App Store, so test with Settings → Developer → Local Experiences or `_XCAppClipURL`). It then polls `SessionService.fetchSession` every 2 s until the status becomes `completed` and uses the received topic IDs to open `WouldYouRatherView`.
3. App Clip (`SelectPreferencesClip/`): `AppClipInvocationRouter` reads `session` from the invocation URL (`onContinueUserActivity` / `onOpenURL`). It marks the session `joined`, lets the person pick liked and hated topics, then calls `submitPreferences`, which sets the status to `completed`. Status lifecycle: `waiting → joined → completed`.
4. `WouldYouRatherView` / `WouldYouRatherViewModel`: creates the `SessionModel` (saved only if there are playable cards) or resumes one (`init(session:)`, used from History). It shuffles, offers a pack of 2 candidate cards from the remaining topics to choose between, then switches to `screenState = .gameplay(topicID)`.
5. `GameplayView` / `GameplayViewModel`: loads the topic's first 5 cards plus one ice-breaking card. A right swipe marks the card `isPicked`, except for ice-breaking cards. It saves `lastIndex` as play goes on, and at the end of a pack removes the topic from `currentTopicIDs`.

## Notes

- `ARCHITECTURE.md` describes a planned layout (`App/`, `Core/`, `Presentation/` and `Domain/` per feature) that the current tree does **not** follow yet. Files actually live in `Features/<Feature>/{Views,ViewModels}` and `Shared/{Components,Data,Extensions,Models}`. Follow its placement rules (a screen and its view model belong to the same feature; something moves to shared code only when two or more features use it) but match the existing folders.
- Design tokens are in `Shared/Extensions` (`Color+extension`, `Font+extension`, `Spacing`, `Radius`, `Icon`). Both targets force `.preferredColorScheme(.light)`.
- Most view models are `ObservableObject` (Combine). `SupabaseTestView`/`SupabaseTestViewModel` are a debug screen for the session flow (names predate the move to Firestore). The `.txt` files in some `ViewModels/`/`Domain/` folders are placeholders.
- `FirebaseConfiguration` holds the Firestore project ID and API key (client keys, not secrets). Access control lives in `firestore.rules` at the repo root (paste it into the Firebase console): documents can be read by ID but not listed, only the `waiting → joined → completed` transitions are allowed, nothing can be deleted from the app, and sessions expire via `expireAt` (also used by a TTL policy). Changing the document fields in `SessionService` means updating the rules too.
