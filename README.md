<p align="center">
  <img src="Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="128" alt="Two Cents icon">
</p>

<h1 align="center">Two Cents</h1>

<p align="center"><b>A shared budget for two, right inside Messages.</b></p>

<p align="center">
  <a href="https://github.com/BisMan-Catholic/TwoCents/actions/workflows/build.yml"><img src="https://github.com/BisMan-Catholic/TwoCents/actions/workflows/build.yml/badge.svg" alt="Build"></a>
  <a href="https://github.com/BisMan-Catholic/TwoCents/actions/workflows/validate.yml"><img src="https://github.com/BisMan-Catholic/TwoCents/actions/workflows/validate.yml/badge.svg" alt="Validate"></a>
  <img src="https://img.shields.io/badge/iOS-27%2B-blue" alt="iOS 27+">
  <img src="https://img.shields.io/badge/price-free-brightgreen" alt="Free">
  <img src="https://img.shields.io/badge/data%20collected-none-brightgreen" alt="Data Not Collected">
</p>

---

Two Cents is a free iPhone app for couples who budget together. Set a monthly amount for each category, and log spending wherever it happens: in the app, in your iMessage thread, with Siri, or automatically when you pay with Apple Pay. Your budget syncs through iCloud, so you both see the same numbers within seconds. No accounts, no ads and no tracking.

On the App Store as **Two Cents: Couples Budget**.

## Features

### 💵 Monthly budgets that make sense at a glance
Give each category a monthly limit, such as Groceries $800 or Gas $300. Two Cents shows what's left in each one, warns you as you get close, and turns red when you go over. You can also set an overall monthly budget above the category total, to leave room for the things you don't plan for. A new month starts fresh automatically.

### 💬 Budget in your iMessage thread
Open Two Cents from the app drawer in your conversation. Log an expense in a couple of taps and it posts a bubble showing the amount, the category and what's left, like *"🛒 $42.00 · Groceries · $358 left"*. You can also share a summary of the whole month. Tap any bubble to see the latest numbers.

### ☁️ Shared through iCloud
One of you creates the budget and sends an invite. The other taps it and you're in the same budget. Two Cents uses Apple's built-in iCloud sharing, so there's nothing to sign up for and your data stays in your own iCloud accounts.

### 👥 Who spent what
Every expense records who logged it. The People tab breaks down each person's spending for the month, by category.

### 🗣️ Siri and Shortcuts
- "Log Gas in Two Cents." Siri asks how much it was.
- "How much is left in Two Cents?"
- "How much is left for Groceries in Two Cents?"

Every action is also available in the Shortcuts app.

### 💳 Automatic Apple Pay logging
Set up a Shortcuts **Transaction** automation once, and every Apple Pay tap is logged on its own. Two Cents remembers which category each store belongs to. Move a purchase once, and future purchases there are filed for you.

### 📥 Import from Apple Card or your bank
Export transactions from Wallet (Apple Card → Card Balance → Export Transactions → CSV), or download a CSV from your bank, and share it to Two Cents. A preview shows every purchase with a category already picked, skips payments and credits, flags anything that's already in your budget, and knows who made each purchase.

Banks without a CSV export? Share or drop a **PDF statement** instead: Two Cents reads the transactions out of it on your device.

With FinanceKit, Two Cents can also read Apple Card, Apple Cash and Savings purchases straight from Wallet, with no file to export (once Apple enables it for the app).

### 🎯 Savings goals and income
Save up for Christmas, a vacation or car repairs, a little each month, and watch the progress bar fill. Log paychecks to see how much income is still **left to assign** after your categories and goals.

### ⛪️ Giving and tithing
Mark a category as giving, and set its limit as a percentage of income, like a 10% tithe. Reports adds up the year's giving for tax time.

### 📊 Reports
A year at a glance: spending by month, totals by category with month-over-month change, and export to CSV or PDF.

### 🧾 Receipts, splits and tags
Snap a photo of the receipt, split one Target run between Groceries and Household, tag expenses like #vacation, and search or filter everything on the Activity tab.

### 🔁 Rollover and recurring bills
Turn on rollover for a category and whatever's left carries into next month, which is good for car repairs or Christmas. Add recurring bills like the mortgage, internet or subscriptions, and they're added on their due day automatically, with a "Coming Up" list so there are no surprises.

### 🧰 Optional planning tools
Turn on only what you want in **Settings → Features**: a monthly plan (budgeted vs. actual), paycheck schedules with third-paycheck months, an emergency-fund goal sized to your expenses, moving last month's leftover into savings, 3- and 6-month averages with suggested limits, giving by recipient with a year-end statement, reimbursements (FSA, HSA, insurance), yearly bills and insurance policies, and debt payoff dates. Already budget in a spreadsheet? Export it as CSV and Two Cents sets up your categories, bills and paychecks from it. **Settings → Reset** starts rollover over, undoes the last import, and more.

### 🔔 Notifications
Get a heads-up when your spouse logs something, when a category hits 80% or goes over, and when the month wraps up.

### ⌚️ Apple Watch and 💻 Mac
Check what's left and log an expense from your wrist. On the Mac, see the whole budget in one window, sort and search every expense, and drop a CSV on the window to import it.

### 📱 Widgets and quick logging
See what's left this month on your Home Screen (small, medium and large), in StandBy, or on the Lock Screen. Add a **Category** widget for Groceries or Gas, or the **Quick Log** widget to log straight into a category. Tap "+" on a widget, or add the **Log Expense** control to Control Center or the Action button, to jump straight to Add Expense.

## Getting started

1. **Set your name.** It appears on the expenses you log.
2. **Create your budget.** Two Cents starts you with common categories. Change the limits or add your own under **Settings → Categories & Limits**.
3. **Invite your spouse.** Go to **Settings → Invite Spouse** and send the invite in Messages. When they open it, your budget shows up on their phone.
   If your spouse already created a budget of their own, that's fine. Opening your invite switches them to the shared budget, and they can delete their old one under **Settings → Budgets** (swipe left). Leaving a shared budget, or deleting one you own, works the same way.
4. **Add Two Cents to your conversation.** In your Messages thread, tap **＋**, then **More**, then **Two Cents**.

### Setting up Apple Pay logging

1. Add the **[Log Wallet Transaction shortcut](https://www.icloud.com/shortcuts/05c7b5dda1ca43bab69aba12426843d8)** (tap the link on your iPhone, then **Add Shortcut**).
2. Open **Shortcuts → Automation → ＋ → Transaction**.
3. Choose the cards to watch, keep **When I Tap**, and pick **Run Immediately**.
4. Add the **Run Shortcut** action, choose **Log Wallet Transaction**, and set its input to **Shortcut Input**.

Every Apple Pay tap is then logged with its amount, merchant and the card it was paid with. Apple doesn't allow sharing automations, only shortcuts, so step 2 is always done by hand.

Prefer not to use the shared shortcut? In step 4, add Two Cents' **Log Wallet Transaction** action instead, and set **Amount**, **Merchant**, **Card or Pass** and **Name** from the Shortcut Input.

The same steps are in the app under **Settings → Siri, Shortcuts & Apple Wallet**.

## About the name and the logo

In Mark 12:41–44, a poor widow puts two small coins into the Temple treasury. Jesus says she gave more than everyone else, because she gave all she had. Two Cents is named for those two coins: small, faithful choices about money, made together.

The logo shows two linked wedding rings beneath a crucifix, for a marriage rooted in Christ, in Marian blue and gold.

## Privacy

Two Cents doesn't collect anything. Your budget lives on your devices and in your iCloud account, and in the accounts of anyone you share it with. The developer can't see it. There are no analytics, ads or third-party SDKs. Read the full [privacy policy](PRIVACY.md).

## Requirements

- iPhone (including iPhone Duo) or iPad with iOS / iPadOS 27 or later
- Apple Watch with watchOS 11 or later (optional)
- Mac with macOS 15 or later (optional)
- iCloud turned on. Sharing needs both people signed in to iCloud.
- Apple Pay logging needs a card in Apple Wallet and a Shortcuts automation.

## Support

Found a bug or have an idea? [Open an issue](https://github.com/BisMan-Catholic/TwoCents/issues).

---

## Development

Two Cents is a SwiftUI app with an iMessage extension and a WidgetKit extension. All three share one Core Data store, which syncs and shares through CloudKit (`NSPersistentCloudKitContainer`, with a private and a shared store). The Xcode project is generated by [XcodeGen](https://github.com/yonaskolb/XcodeGen) from `project.yml`.

```sh
brew install xcodegen
xcodegen
open TwoCents.xcodeproj
```

Set your Team ID under **Signing & Capabilities**, or with `DEVELOPMENT_TEAM` in `project.yml` (keep it out of commits), then run on a device signed in to iCloud.

| Folder | What's in it |
|---|---|
| `Shared/` | Data model, the CloudKit stack, budget logic and money formatting |
| `App/` | SwiftUI app, share-acceptance handling, App Intents for Siri, Shortcuts and Wallet |
| `Messages/` | iMessage app extension |
| `Widget/` | Home and Lock Screen widgets, Control Center control |
| `Mac/` | macOS app |
| `Watch/` | Apple Watch app |
| `Tests/` | Unit tests for the CSV importer, with a made-up Apple Card file |
| `Resources/` | Asset catalogs and the privacy manifest |
| `UITests/` | UI tests that capture the App Store screenshots |
| `fastlane/` | App Store submission and screenshot upload lanes |

**Why Core Data and not SwiftData?** SwiftData's CloudKit sync can't share a store with another iCloud user. Core Data can. The `Household` object is the share root, and its categories, expenses and merchant rules are shared along with it.

### Continuous integration and releases

The workflows are short callers of the shared ones in [BisMan-Catholic/.github](https://github.com/BisMan-Catholic/.github), which every BisMan Catholic app uses.

| Workflow | Runs when | What it does |
|---|---|---|
| **Build** | Every push to `main`, every pull request, and weekly | Builds the iPhone and Mac apps for the simulator and runs the unit tests |
| **Validate** | Every push to `main` and every pull request | Checks the repo against the BisMan Catholic standards |
| **Draft Release** | Every push to `main` | Keeps a draft GitHub release for the version in `project.yml`, with its CHANGELOG notes |
| **TestFlight** | A `v*` tag is pushed (when a draft release is published), or by hand | Builds signed iPhone and Mac copies, uploads them to TestFlight, then runs Screenshots |
| **Screenshots** | After TestFlight, by hand, or when committed screenshots change on `main` | Captures App Store screenshots in the simulator and uploads them, iMessage ones included |
| **App Store Release** | Started by hand | Submits a TestFlight build for App Review |

See [docs/RELEASING.md](docs/RELEASING.md) for Two Cents' own setup, and the [shared README](https://github.com/BisMan-Catholic/.github#releases) for the release steps.

## License

© 2026 Bisman Automations. All rights reserved.
