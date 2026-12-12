# Releasing Two Cents

## One-time setup

### 1. Organization setup

The App Store Connect API key, the `ASC_*` and `APPLE_TEAM_ID` organization secrets, the `xcode-27` runner and the `app-store` approval environment are set up once for every BisMan Catholic app. See **One-time setup** in [BisMan-Catholic/.github](https://github.com/BisMan-Catholic/.github#one-time-setup).

### 2. CloudKit production schema

TestFlight and App Store builds use the **Production** CloudKit environment, which only has record types that were deployed from Development. That includes the system `cloudkit.share` type, which Development only gets once a share has been saved. Without it, inviting a spouse fails with *"Cannot create new type cloudkit.share in production schema"*.

1. Connect your iPhone to your Mac, unlock it, and run:
   ```sh
   TEAM_ID=YOUR_TEAM_ID scripts/setup-cloudkit-schema.sh
   ```
   This builds and installs a Debug copy and launches it in schema setup mode. That mode uses a throwaway store, creates every record type plus a temporary share, then cleans up. The script then opens the CloudKit Console.
2. In the console, go to **Development → Deploy Schema Changes… → Deploy**.
3. Reinstall Two Cents from TestFlight, since the script replaced it with the Debug copy.

Do this again whenever the data model changes. A Debug build's **Settings → Developer → Initialize CloudKit Schema** does the same thing from inside the app.

## Data model changes

The Core Data model is defined in code in `Shared/Model.swift` and versioned (`BudgetModel.v1`, `BudgetModel.v2`, `BudgetModel.shared` = v3 for 1.2). To change it:

1. Add a new version in `make(version:)`. Only *add* optional or defaulted attributes, entities and relationships; never rename or remove anything (CloudKit Production can't drop fields).
2. Add a migration stage in `PersistenceController.stagedMigrationManager()`.
3. Run `scripts/setup-cloudkit-schema.sh`, then deploy the CloudKit schema to Production **before** shipping the build.

If a store ever fails to migrate, the app deletes the local copy and downloads everything from iCloud again.

**1.2 adds model version 3** (Income, Goal, GoalContribution, and new category and expense fields, including the receipt image, which syncs as an asset). Before releasing 1.2, run the Debug build's **Initialize CloudKit Schema** (or `scripts/setup-cloudkit-schema.sh`) and deploy the schema to Production, the same as for 1.1.

**1.3 adds model version 4** (Expense.paymentCard and excludeFromBudget, Income.externalID). Deploy the CloudKit schema again before releasing 1.3.

**1.4 adds model version 5** (PaySchedule and Debt record types; new fields on Household, BudgetCategory, Expense, RecurringBill, Goal and GoalContribution). Initialize the CloudKit schema from a 1.4 Debug build and deploy it to Production before releasing 1.4, or 1.3 and older devices won't see the new data and 1.4 devices can't save it.

**1.4 also adds model version 6** (MerchantRule.displayName, for merchant names). Version 5 shipped to TestFlight first, so it stays as its own migration stage. Initialize the CloudKit schema again from a Debug build that has version 6 and deploy it before releasing 1.4.

## Apple Card import (FinanceKit)

The Apple Card import uses FinanceKit, which needs a managed entitlement from Apple:

- Apple grants it only to **organization** developer accounts. The **Account Holder** requests it at <https://developer.apple.com/contact/request/financekit/>.
- Without the entitlement, any FinanceKit call crashes the app. So the code in `App/AppleCardImport.swift` only compiles when the `FINANCEKIT` Swift flag is set. Release builds leave it out, and Settings shows no Apple Card section. CI sets the flag so the code keeps building.

Once Apple approves the request for the app's bundle ID:

1. In `project.yml`, add to the TwoCents target's `entitlements.properties`:
   `com.apple.developer.financekit: [financial-data]`
2. In the same target's `settings.base`, add:
   `SWIFT_ACTIVE_COMPILATION_CONDITIONS: $(inherited) FINANCEKIT`
3. Run TestFlight. Settings → Apple Card appears on iPhones where Wallet has Apple Card, Apple Cash or Savings.

`NSFinancialDataUsageDescription` is already in the Info.plist.

## Platforms

- **iPhone**, with the **Apple Watch** app embedded: one archive and upload, done by the TestFlight workflow's main job.
- **Mac**: a separate archive with the same bundle ID (universal purchase), done by the workflow's `mac` job. The app record in App Store Connect needs the **macOS** platform added once (App Store Connect → the app → Add Platform → macOS).

## Shipping a version

Releases follow the shared steps in [BisMan-Catholic/.github](https://github.com/BisMan-Catholic/.github#releases):

1. On the release branch, update `MARKETING_VERSION` in `project.yml` and date the `## [X.Y.Z] - YYYY-MM-DD` section in `CHANGELOG.md`, with its link at the bottom.
2. **Merge the release branch to main.** **Draft Release** creates or refreshes the draft `vX.Y.Z`, whose notes are just that version's CHANGELOG section and a **Full Changelog** link.
3. **Review the draft and publish it.** Publishing creates the tag. **TestFlight** checks the tag against `project.yml` and the CHANGELOG, uploads the iPhone app (with the Apple Watch app inside) and the Mac app, then runs **Screenshots**.
4. Test in TestFlight, then run **App Store Release** with the version (and the build number, if not the latest). It submits the iPhone app by default; pick **all** or **macOS** to submit the Mac app too.

Builds from a release branch before it merges: run **TestFlight** by hand from **Actions → TestFlight → Run workflow** on that branch. **Screenshots** can also be run by hand on any branch (untick **upload** to only capture them).

## Screenshots

After every TestFlight upload, the **Screenshots** workflow runs (you can also run it by hand from the Actions tab, on any branch). Its settings are in `.github/workflows/screenshots.yml`; the steps are the shared ones. It launches the app in screenshot mode (an in-memory budget with demo data, no iCloud) on the newest iPhone Pro and Pro Max simulators. `UITests/ScreenshotTests.swift` captures:

- **App:** Budget, Activity, People, Add Expense
- **iMessage:** the real Two Cents Messages views shown inside a Messages-style conversation

The images are attached to the workflow run as **app-store-screenshots-X.Y.Z**, then uploaded to App Store Connect with `fastlane upload_screenshots`, replacing the previous set. The iMessage screenshots are uploaded afterwards by `scripts/upload_imessage_screenshots.py`, since deliver doesn't know their sizes. A screenshot problem never fails the TestFlight run. If the upload step fails (for example, fastlane doesn't support a new screen size yet), download the artifact and drag the images into App Store Connect.

To change the demo data, edit `Shared/ScreenshotMode.swift`. To change which screens are captured, edit `UITests/ScreenshotTests.swift`.

From 1.3, Two Cents supports iPad (`TARGETED_DEVICE_FAMILY = 1,2`), so App Store Connect needs **13-inch iPad** screenshots for both the app and the iMessage app. The Screenshots workflow captures them on the newest 13-inch iPad Pro simulator. iPad support can't be removed after it ships.

**iPhone Duo:** the full-screen layout needs the iOS 27.1 SDK (Xcode 27.1); the **Build** run shows which SDKs the runner has. The workflow also captures iPhone Duo screenshots, but fastlane doesn't upload that size yet, so they're saved in the run's artifact (`screenshots-duo`) for dragging into App Store Connect. Screenshots there add an "iPhone Duo" badge to the product page.

To capture screenshots without uploading them, run the Screenshots workflow by hand and untick **upload** (only possible once the workflow is on main), or push a commit to a `release/*` branch with `[screenshots]` in its message.

## Custom product pages

Four extra product pages (iMessage, Faith and Giving, Apple Card Import, Goals and Reports) can be created once the app is live. See [CUSTOM_PRODUCT_PAGES.md](CUSTOM_PRODUCT_PAGES.md).

## Before the first submission

Fill in the store listing in App Store Connect:

- Description, keywords and support URL
- Check the uploaded screenshots for the app *and* the iMessage app
- Review notes: sharing needs two Apple Accounts, and Apple Pay logging is a Shortcuts automation the user sets up
- The EU trader status declaration under Business, needed to distribute in the EU
