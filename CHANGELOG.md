# Changelog

All notable changes to Two Cents are documented here.

## [1.1.0] - Unreleased

### Added
- **Import transactions** from Apple Card (Wallet → Apple Card → Card Balance → Export Transactions → CSV) or most bank CSV exports. Share the file to Two Cents, drop it on the Mac app, or use Settings → Import Transactions. A preview skips payments and credits, flags likely duplicates, maps card categories to yours, and matches each card holder to a person in the app.
- **Rollover**: unspent money in a category (or overspending) carries into next month.
- **Recurring bills**: the mortgage, utilities and subscriptions are added automatically on their due day, with a "Coming Up" list on the Budget tab.
- **Notifications** when your spouse logs an expense, when a category reaches 80% or goes over, and at the end of the month. Each can be turned off in Settings.
- **Quick logging**: a Control Center / Lock Screen / Action button control, and a "+" on the Home Screen widget, open Add Expense directly.
- **Mac app**: the full budget in a window, with a sortable activity table, drag-and-drop CSV import and keyboard shortcuts. Universal purchase with the iPhone app.
- **Apple Watch app**: see what's left this month and log an expense from your wrist.

### Changed
- Expense messages also show what's left of the whole month's budget, not just the category, and the progress bars in message bubbles draw correctly.
- The Budget and People tabs always show which month you're looking at.
- Tap the month to jump straight to any month and year instead of stepping back one month at a time.

## [1.0.0] - 2026-12-05

First release.

### Added
- Monthly budgets with a limit for each category, progress bars and over-budget warnings
- Optional overall monthly budget above the category total, with the unassigned amount shown on the Budget tab
- Settings → Budgets: switch between budgets, delete one you own, or leave one shared with you
- iCloud sharing: invite your spouse from Settings and work in the same budget on both phones, with a "Joining…" banner while an invite is accepted
- Settings → iCloud Sync shows sync status and explains any sharing errors
- iMessage app: log an expense from your conversation and post a bubble showing what's left, or share the month's summary
- Who-spent-what breakdown by person and category
- Siri and Shortcuts: Log Expense, Budget Remaining, and Log Wallet Transaction
- Automatic Apple Pay logging through a Shortcuts Transaction automation, with per-store category memory and duplicate protection
- Home Screen widgets (small, medium, large) and Lock Screen widgets (circular, rectangular)
- Activity feed with editing and deletion, and an editor for categories and limits
- App icon and iMessage icon: linked wedding rings beneath a crucifix, in Marian blue and gold

[1.1.0]: https://github.com/BisMan-Catholic/TwoCents/releases/tag/v1.1.0
[1.0.0]: https://github.com/BisMan-Catholic/TwoCents/releases/tag/v1.0.0
