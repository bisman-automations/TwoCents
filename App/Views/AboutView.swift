import SwiftUI

/// Settings → About: version, helpful links and a little background. Shared by the
/// iPhone, iPad and Mac apps.
struct AboutView: View {
    private static let appStoreID = "6843227311"
    private static let repo = "https://github.com/bisman-automations/TwoCents"

    @State private var account = "Checking…"

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }
    private var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
    }
    private var versionLine: String { "Version \(version) (\(build))" }

    var body: some View {
        List {
            Section {
                VStack(spacing: 8) {
                    Image("AboutIcon")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 88, height: 88)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .accessibilityHidden(true)
                    Text("Two Cents").font(.title2.bold())
                    Text(versionLine)
                        .font(.subheadline).foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Text("A shared budget for married couples.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }

            Section("This Device") {
                LabeledContent("Version", value: version)
                LabeledContent("Build", value: build)
                LabeledContent("iCloud", value: account)
                #if os(iOS)
                LabeledContent("System", value: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)")
                #else
                LabeledContent("System", value: "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
                #endif
            }

            Section("Help & Feedback") {
                Link(destination: URL(string: "\(Self.repo)/blob/main/README.md#getting-started")!) {
                    Label("How to Use Two Cents", systemImage: "questionmark.circle")
                }
                Link(destination: URL(string: "\(Self.repo)/releases")!) {
                    Label("What's New", systemImage: "sparkles")
                }
                Link(destination: URL(string: "\(Self.repo)/issues/new?body=" + feedbackBody)!) {
                    Label("Report a Problem or Suggest an Idea", systemImage: "exclamationmark.bubble")
                }
                Link(destination: URL(string: "https://apps.apple.com/app/id\(Self.appStoreID)?action=write-review")!) {
                    Label("Rate Two Cents", systemImage: "star")
                }
                ShareLink(item: URL(string: "https://apps.apple.com/app/id\(Self.appStoreID)")!,
                          message: Text("We use Two Cents to keep our budget together. It's free:")) {
                    Label("Tell a Friend", systemImage: "square.and.arrow.up")
                }
            }

            Section {
                Link(destination: URL(string: "\(Self.repo)/blob/main/PRIVACY.md")!) {
                    Label("Privacy Policy", systemImage: "hand.raised")
                }
                Link(destination: URL(string: Self.repo)!) {
                    Label("Source Code", systemImage: "chevron.left.forwardslash.chevron.right")
                }
            } header: {
                Text("Privacy")
            } footer: {
                Text("Your budget is stored only in your iCloud account and the accounts you share it with. Two Cents has no servers, no ads and no tracking, and the developer can't see your data.")
            }

            Section {
                Text("The icon shows a crucifix above two wedding rings: a marriage with Christ at its center. Two Cents is made for couples who share one budget, and every purchase is worth talking over, even if it's just your two cents.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("About the Name")
            } footer: {
                Text("Made by Bisman Automations · Free, with no in-app purchases")
            }
        }
        .navigationTitle("About")
        .task {
            let status = try? await PersistenceController.shared.cloudKitContainer.accountStatus()
            account = switch status {
            case .available: "Signed in"
            case .noAccount: "Not signed in"
            case .restricted: "Restricted"
            case .temporarilyUnavailable: "Temporarily unavailable"
            default: "Unknown"
            }
        }
    }

    /// Prefills a GitHub issue with the version, so bug reports say which build they're about.
    private var feedbackBody: String {
        let text = "\n\n---\nTwo Cents \(version) (\(build))"
        return text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
    }
}
