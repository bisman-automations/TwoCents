# Two Cents: notes for Claude and other coding agents

A shared monthly budget for couples: an iPhone app with an iMessage app,
widgets and an Apple Watch app, and a Mac app (one universal-purchase App
Store app, listed as "Two Cents: Couples Budget"). Built with XcodeGen;
shipped through TestFlight and the App Store. Read this before changing
anything.

## Layout

- `project.yml`: the XcodeGen spec. Schemes `TwoCents` (iPhone, with
  `TwoCentsMessages`, `TwoCentsWidget` and `TwoCentsWatch` inside) and
  `TwoCentsMac`.
- `Shared/`: the Core Data model (versioned in code), the CloudKit stack,
  budget logic and money formatting. `App/`, `Messages/`, `Widget/`,
  `Watch/`, `Mac/`: the apps and extensions. `Resources/`: asset catalogs and
  `PrivacyInfo.xcprivacy`.
- `Tests/`: unit tests (made-up data only). `UITests/ScreenshotTests.swift`:
  App Store screenshots, driven by screenshot mode (`Shared/ScreenshotMode.swift`).
- `scripts/upload_imessage_screenshots.py`: uploads the iMessage screenshots
  (deliver doesn't know their sizes). `scripts/setup-cloudkit-schema.sh`:
  creates the CloudKit schema in Development for deploying to Production.
- `docs/RELEASING.md`: Two Cents' own release setup. `README.md` is user
  documentation; `CHANGELOG.md` the release history; `PRIVACY.md` the
  privacy policy (mirrored on bisman-catholic.github.io).

## Identifiers

Bundle ID `com.bismanautomations.twocents` (`.messages`, `.widget`, and the
Watch and Mac apps), App Group `group.com.bismanautomations.twocents`, iCloud
container `iCloud.com.bismanautomations.twocents`. They keep the
bisman-automations prefix from before the repo moved and never change.

## Branches

Each version has a release branch (`release/1.1`, `release/1.2`, ...),
stacked: each one's draft pull request is based on the previous one, and
`release/1.1` on `main`. A change for every version goes in the lowest
branch it applies to, then gets merged up the stack. A release branch merges
to `main` once the version before it is out on the App Store. Builds from a
release branch come from running **TestFlight** by hand on it.

## Checks

The shared checks below, plus the Mac app:

```
xcodebuild build-for-testing -project TwoCents.xcodeproj -scheme TwoCentsMac \
  -destination 'generic/platform=macOS' CODE_SIGNING_ALLOWED=NO
```

and the unit tests (`-only-testing:TwoCentsTests` on an iPhone simulator).

## Conventions

- Never commit real bank, Apple Card or budget files, or a Team ID. Tests and
  screenshots use made-up data.
- Donavan creates and enters every credential himself. Ask before revoking
  anything, deleting anything, or deploying the CloudKit schema to
  Production.
- Write commit messages in a file and commit with `git commit -F`.
- Don't push to a release branch while a **Screenshots** run is going on it.
- Core Data changes add a model version and a migration stage; only add
  optional or defaulted attributes (CloudKit Production can't drop fields).
- Why Core Data and not SwiftData: SwiftData's CloudKit sync can't share a
  store with another iCloud user.

## Open decisions

- The Mac and Watch apps target macOS 15 and watchOS 11 while the iPhone app
  needs iOS 27; the other apps target 27 everywhere. Decide whether to raise
  them, or note here why not.

<!-- BEGIN BisMan-Catholic shared rules -->
<!-- This block is the same in every BisMan-Catholic repo. Edit it in
     BisMan-Catholic/.github (templates/CLAUDE.shared.md) and copy it to
     every repo; the Validate workflow's "standards" job checks it matches. -->

## Shared rules (every BisMan-Catholic repo)

### Releases

- The version lives in `MARKETING_VERSION` in `project.yml`. CI sets the
  build number (`CURRENT_PROJECT_VERSION`) to the workflow run number, so
  never bump it by hand.
- Versions follow [Semantic Versioning](https://semver.org): patch for fixes,
  translations, docs and CI; minor for new features, screens, widgets or
  intents; major when something users rely on is removed or their data has to
  be migrated in a way they'll notice.
- Check what is released before choosing a version:
  `git ls-remote --tags origin | awk -F/ '{print $3}' | sort -V | tail -1`
  (`sort -V`: plain sorting puts `v1.10.0` before `v1.9.0`). Never add
  changes to a released version. If `MARKETING_VERSION` has no tag yet, add
  to its CHANGELOG section instead of bumping again.
- In the release commit, named `Release X.Y.Z`, bump `MARKETING_VERSION` and
  write the notes directly under a new `## [X.Y.Z] - YYYY-MM-DD` heading in
  `CHANGELOG.md` (Keep a Changelog: Added, Changed, Deprecated, Removed,
  Fixed, Security), with that version's link at the bottom. There is no
  `## [Unreleased]` section. The standards check fails if one is present.
- Ask Donavan before every push. Push fast-forward only: never force-push,
  rebase or amend anything already pushed, or rewrite history in any other
  way.
- Pushing to `main` runs **Draft release**, which creates or refreshes a
  draft `vX.Y.Z` whose notes are just that version's CHANGELOG section and a
  Full Changelog link. **Donavan publishes the draft himself**; publishing
  creates the tag, and the tag runs **TestFlight**. Never create or push
  tags, publish releases, edit published releases, or run **App Store
  Release**.
- TestFlight first checks that the tag matches `project.yml` and the
  CHANGELOG and is on `main`. If it fails, fix it with a new patch release,
  not by moving the tag.

### Commits

- Author commits as `Donavan Becker <donavan.becker@icloud.com>` (set
  `git config user.name` / `user.email` in the clone). Credit an AI
  assistant with a `Co-Authored-By:` trailer if you like, never as the author.
- Subject lines are plain, imperative and say what changed for the user
  ("Show what's left in each category on the widget"). No `fix:`/`feat:`
  prefixes. Release commits are "Release X.Y.Z".
- Commit and push only when asked.

### CI (shared workflows)

- `.github/workflows/` holds thin callers of the reusable workflows in
  [BisMan-Catholic/.github](https://github.com/BisMan-Catholic/.github):
  `build.yml` (each scheme for its platform, package and unit tests),
  `validate.yml` (standards), `draft-release.yml`, `testflight.yml`,
  `app-store-release.yml` and, optionally, `screenshots.yml`. Don't add
  steps or other jobs to the callers. Use the shared workflow's inputs, or
  change the shared workflow so every app gets the improvement.
- The App Store Connect API key and Team ID are organization secrets
  (`ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8`, `APPLE_TEAM_ID`), passed with
  `secrets: inherit`. Never write them, or a `.p8` file, into the repo.
- A workflow only this repo needs (a server deploy, a data sync) starts with
  `# Repo-specific: <why>`. Everything else is a shared caller.
- TestFlight archives are signed ad hoc and signed for the App Store at
  upload, so no Apple Development certificate is made. Don't switch a repo
  to `archive-signing: automatic` without a reason.
- The apps target the newest major OS (27) only, unless this repo's notes
  above say why it supports older ones. Changing the minimum means changing
  `project.yml`, the README's badge and Requirements, and a CHANGELOG entry
  together.

### Before saying work is done

Generate the project and build every target the way CI does:

```
xcodegen
xcodebuild build-for-testing -project <App>.xcodeproj -scheme <App> \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO
```

Also run the unit tests when the repo has them, build each other platform in
`build.yml`, and run the standards check:
`python <path to BisMan-Catholic/.github>/scripts/check_repo.py .`.
Without a Mac, say what couldn't be built.

### Code and docs

- Change `project.yml`, never a generated `.xcodeproj`, `Info.plist` or
  entitlements file. `DEVELOPMENT_TEAM` stays `YOUR_TEAM_ID` in git.
- Bundle IDs, App Group and iCloud container IDs, CloudKit record types and
  fields, App Intent identifiers and widget kinds never change after a
  release. Data model changes are migrations; when the CloudKit schema
  changes, say so in the CHANGELOG and remind Donavan to deploy it to
  Production before the TestFlight build is tested.
- Keep the privacy promise: no analytics, ads, tracking or third-party SDKs,
  and no data leaves the user's devices and iCloud except what they choose to
  share. When what the app accesses changes, update `PRIVACY.md` and
  `PrivacyInfo.xcprivacy` in the same commit.
- Never put personal details in the repo (README, CHANGELOG, code, tests,
  screenshots, demo data): no names, email addresses, Team IDs, account or
  device identifiers, or real health or financial data. Use placeholders.
- `README.md` is user documentation with the standard header (icon, name,
  promise, badges) and sections Features, Getting started, Privacy,
  Requirements, Support, Development, License. Use plain language and the
  names the app's UI uses.
<!-- END BisMan-Catholic shared rules -->
