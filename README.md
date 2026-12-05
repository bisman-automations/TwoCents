# Two Cents

A shared budget for two people. Log expenses in the app, in an iMessage conversation, with Siri, or automatically when you tap a card in Apple Wallet. Everything syncs over iCloud, so you both see the same numbers.

- **Monthly category limits.** Each category gets a monthly amount ("Groceries $800"), and you see what's left.
- **iMessage app.** Log an expense from your conversation and post a bubble showing what's left in that category, or share the month's summary.
- **iCloud sharing.** One person creates the budget and invites the other with Apple's standard iCloud share sheet. No accounts and no server.
- **Who spent what.** Each person's spending for the month, broken down by category.
- **Siri and Shortcuts.** "Log Gas in Two Cents", "How much is left in Two Cents?"
- **Apple Wallet.** A Shortcuts Transaction automation logs every Apple Pay tap and files it by merchant.
- **Widgets.** Home Screen (small, medium, large) and Lock Screen (circular, rectangular).

Requires iOS 27.

## How it fits together

```
App ─────────────┐
Messages ext ────┼──► Core Data store in the App Group ◄──► NSPersistentCloudKitContainer
App Intents ─────┘          │                                 ├─ private DB (your budget)
                            ▼                                 └─ shared DB (partner's budget)
                 widget-snapshot.json ──► Widget
```

| Folder | What's in it |
|---|---|
| `Shared/` | Core Data model (defined in code), the CloudKit stack, budget logic and money formatting. Compiled into the app and the Messages extension. |
| `App/` | SwiftUI app, the share-acceptance scene delegate, and App Intents for Siri, Shortcuts and Wallet |
| `Messages/` | iMessage app extension |
| `Widget/` | WidgetKit extension. It reads a JSON snapshot instead of opening the database. |
| `Resources/` | Asset catalogs and the privacy manifest |

**Why Core Data and not SwiftData?** SwiftData's CloudKit sync can't share a store with another iCloud user. `NSPersistentCloudKitContainer` can. The `Household` object is the share root, and its categories, expenses and merchant rules are shared along with it.

**Spender names** are set per device on first launch. Each expense records who logged it.

## Setup

1. Install [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`
2. In `project.yml`, set `DEVELOPMENT_TEAM`, `APP_BUNDLE_ID`, `APP_GROUP_ID` and `ICLOUD_CONTAINER_ID` to your own values.
3. Run `xcodegen` and open `TwoCents.xcodeproj`.
4. Build and run on a device that's signed in to iCloud. Xcode's automatic signing registers the App Group and the iCloud container for all three targets.
5. In a Debug build, go to **Settings → Developer → Initialize CloudKit Schema** once. This creates every record type in the CloudKit Development environment.

### Testing sharing

You need two Apple Accounts, for example your device and a second device or TestFlight tester.

1. Device A: create the budget, then **Settings → Invite Partner**, and send the invite with Messages.
2. Device B: open the link. Two Cents opens, accepts the invite, and the budget appears.
3. Add an expense on either device. It shows up on the other within seconds while both apps are open. In the background, it arrives on the next silent push.

### Wallet automation

Shortcuts → Automation → **+** → **Transaction** → choose cards → **Run Immediately** → add the **Log Wallet Transaction** action. Map Amount, Merchant and Card or Pass from the Shortcut Input. The same steps are in the app under Settings → Siri, Shortcuts & Apple Wallet.

The first purchase at a new merchant goes to **Other**. Recategorize it once, and later purchases there are filed automatically.

### Siri

App Shortcut phrases can't include a dollar amount, so "Log Gas in Two Cents" makes Siri ask "How much was it?" To log in one breath, add a personal shortcut in the Shortcuts app with the amount as a parameter.

## CI/CD

| Workflow | Runs when | What it does |
|---|---|---|
| **CI** (`ci.yml`) | Every push to `main` and every PR | Builds all three targets for the simulator. No signing. |
| **TestFlight** (`testflight.yml`) | You push a tag like `v1.0.0`, or run it from the Actions tab | Archives a signed Release build and uploads it to TestFlight. The build number is the run number. |
| **App Store Release** (`app-store-release.yml`) | You run it from the Actions tab | Submits a TestFlight build for App Review, and can release it automatically on approval |

Signing is cloud-managed: Xcode uses an App Store Connect API key to create the distribution certificate and profiles, so there are no certificates to export.

### One-time setup

1. In App Store Connect, go to **Users and Access → Integrations → App Store Connect API → Team Keys** and generate a key with the **Admin** role. Admin is required for cloud-managed signing. Download the `.p8` file; Apple only lets you download it once.
2. In the GitHub repo, go to **Settings → Secrets and variables → Actions** and add:

   | Secret | Value |
   |---|---|
   | `ASC_KEY_ID` | The key's ID |
   | `ASC_ISSUER_ID` | The Issuer ID shown above the keys list |
   | `ASC_KEY_P8` | The full contents of the `.p8` file, including the BEGIN/END lines |
   | `APPLE_TEAM_ID` | Your 10-character Team ID |

3. Optional: under **Settings → Environments**, create an environment named `app-store` with yourself as a required reviewer, so every submission needs one approval click.

### Shipping a version

```sh
git tag v1.0.0 && git push origin v1.0.0   # builds and uploads to TestFlight
```

Test the build in TestFlight. Then go to **Actions → App Store Release → Run workflow** with version `1.0.0`.

## Publishing to the App Store (free)

- [ ] Create the app record in App Store Connect to reserve the name. If "Two Cents" is taken, use something like "Two Cents: Couples Budget". Set the price to Free.
- [ ] In the CloudKit Console, **deploy the schema to Production**. TestFlight and App Store builds use Production, and sharing fails without it.
- [ ] Change `aps-environment` to `production` for release. Xcode's Archive signing usually handles this automatically.
- [ ] Replace the placeholder icons in `Resources/`. The app icon is 1024×1024. The iMessage icon set has 12 sizes, including the 1024×768 Messages App Store image.
- [ ] Screenshots for the app *and* for the iMessage app. App Store Connect has a separate iMessage section.
- [ ] App Privacy: **Data Not Collected.** All data lives in the users' own iCloud accounts, and the developer can't access it. The privacy manifest (`Resources/PrivacyInfo.xcprivacy`) declares the App Group UserDefaults and file-timestamp API reasons.
- [ ] Privacy policy URL: [`PRIVACY.md`](PRIVACY.md) in this repo, which Settings links to. A GitHub Pages copy works too.
- [ ] Export compliance: `ITSAppUsesNonExemptEncryption` is already `false`.
- [ ] App Review notes: explain that sharing needs two Apple Accounts, and that the Wallet feature is a user-built Shortcuts automation.

## Ideas for later

- **FinanceKit** can read Apple Card, Apple Cash and Savings transactions directly, without an automation. It needs a managed entitlement that you request from Apple.
- Interactive widget button for quick logging
- Rollover of unspent category money
- Recurring bills
