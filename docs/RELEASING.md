# Releasing Two Cents

## One-time setup

### 1. App Store Connect API key

1. In App Store Connect, go to **Users and Access → Integrations → App Store Connect API**.
2. Under **Team Keys**, click **＋**. Name the key `GitHub Actions` and give it the **Admin** role. Admin is required, because Xcode uses the key to create the distribution certificate and provisioning profiles in the cloud.
3. Download the `.p8` file. Apple only lets you download it once.
4. Note the **Key ID** (in the key's row) and the **Issuer ID** (above the list).

### 2. GitHub secrets

In the repo, go to **Settings → Secrets and variables → Actions → New repository secret** and add:

| Secret | Value |
|---|---|
| `ASC_KEY_ID` | The Key ID |
| `ASC_ISSUER_ID` | The Issuer ID |
| `ASC_KEY_P8` | The full contents of the `.p8` file, including the `-----BEGIN PRIVATE KEY-----` and `-----END PRIVATE KEY-----` lines |
| `APPLE_TEAM_ID` | Your 10-character Team ID (Apple Developer → Membership details) |

### 3. Approval gate (optional, recommended)

Under **Settings → Environments → New environment**, create one named `app-store` and add yourself as a **required reviewer**. Every App Store submission then waits for your approval.

### 4. CloudKit production schema

TestFlight and App Store builds use the **Production** CloudKit environment.

1. Run a Debug build on a device and tap **Settings → Developer → Initialize CloudKit Schema**.
2. In the [CloudKit Console](https://icloud.developer.apple.com), open the container and choose **Deploy Schema Changes…** to push it to Production.

Do this again whenever the data model changes.

## Shipping a version

1. Update `MARKETING_VERSION` in `project.yml` and add a section to `CHANGELOG.md`.
2. Create a GitHub release with the tag `vX.Y.Z` and the CHANGELOG section as its notes. Save it as a draft first, if you like.
3. **Publish the release.** Publishing creates the tag, and the **TestFlight** workflow builds and uploads. The build number is the workflow run number.
4. After Apple finishes processing, the build shows up in TestFlight. Test it, including sharing between two Apple Accounts.
5. Go to **Actions → App Store Release → Run workflow** and enter the version, plus the build number if you don't want the latest one. Tick **auto_release** to go live as soon as Apple approves it.

Before the first submission, fill in the store listing in App Store Connect:

- Description, keywords and support URL
- Screenshots for the app *and* the iMessage app
- Review notes: sharing needs two Apple Accounts, and Apple Pay logging is a Shortcuts automation the user sets up
- The EU trader status declaration under Business, needed to distribute in the EU
