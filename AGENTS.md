# Mise: agent notes

Native SwiftUI iOS 17+ app (shown on the phone as **Body**, bundle ID `com.wp7luuc385.body`; code/project still named Mise), generated with XcodeGen (`project.yml`; never hand-edit `Mise.xcodeproj`, run `xcodegen generate`).
Build/test: `xcodebuild -project Mise.xcodeproj -scheme Mise -destination 'platform=iOS Simulator,name=iPhone 17' test` (unit + UI tests; live OpenAI tests are skipped unless `TEST_RUNNER_OPENAI_API_KEY` is set).
Durable decisions and gotchas: `.ai/memory/NOTES.md`. Read it before changing data sources, the OpenAI integration, or the food table.
