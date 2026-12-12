# Custom product pages

Four extra App Store product pages, each for a different audience, each with its own
URL. They're defined in `fastlane/custom_product_pages.json`.

| Page | For | Deep link |
|---|---|---|
| Budget in iMessage | Couples who talk money over Messages | Activity tab |
| Faith and Giving | Catholic and Christian couples who tithe | Reports tab |
| Apple Card Import | People who want their card spending in without typing | Activity tab |
| Goals and Reports | Savers and planners | Reports tab |

The deep links (`twocents://tab/<name>`) open Two Cents on that tab when someone taps
Open on the page (iOS 18 and later).

## Screenshots

The Screenshots workflow's `testCustomProductPageScreenshots` test captures the extra
screens (named `cpp-…`). They're saved in the run's artifact under
`custom-product-pages/` and aren't uploaded to the default product page. Each page also
reuses some default screenshots (`01-Budget`, `iMessage-01-Bubbles`…).

Screenshots must show the app people actually download. The Goals and Reports page needs
1.2 to be live, and the Apple Card Import page shows 1.3 features (which card), so
create each page once its version is on the App Store.

## Creating the pages

Apple only allows custom product pages once the app is **Ready for Distribution**.

1. Run **Actions → Screenshots** (untick upload if you only want the images), or use a
   recent run. Note its run ID (the number in the run's URL).
2. Run **Actions → Custom Product Pages** with that run ID. Leave **dry_run** ticked
   the first time: it checks every screenshot is there and lists what it would create.
3. Run it again with dry_run unticked. It creates or updates the pages, uploads the
   screenshots and prints each page's URL.
4. In App Store Connect → Custom Product Pages, open each page and **Add for Review**.
   Pages can go in with an app version or on their own.

Keywords: a page can use keywords from the app's latest approved version. Add them in
App Store Connect if you want a page to show up in search for those keywords.
