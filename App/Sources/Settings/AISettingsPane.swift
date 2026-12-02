import SwiftUI
import SparkKit

/// Inställningar › AI: what Flimmer has told and been told about text requests and prices, on
/// this Mac. The services whose notice has been shown, each with Visa igen
/// (`TextServiceNotice`), and the services an unknown price has been accepted for, each with
/// Ta tillbaka (`UnknownPriceConsent`). Shown in both ways of working.
struct AISettingsPane: View {
    var body: some View {
        Form {
            TextNoticeSection()
            UnknownPriceSection()
        }
        .formStyle(.grouped)
    }
}

/// One row per service the notice "Skicka till <tjänst>?" has been shown and answered for:
/// "Beskedet visat" (with pictures, when that notice said pictures go) and Visa igen, after which
/// the next text request to the service shows it again.
struct TextNoticeSection: View {
    private let notice = TextServiceNotice.shared

    var body: some View {
        Section {
            if notice.services.isEmpty {
                Text(L("settings.textNotice.none")).foregroundStyle(.secondary)
                    .accessibilityIdentifier("settings.textNotice.none")
            }
            ForEach(notice.services) { service in
                LabeledContent {
                    HStack(spacing: 10) {
                        Text(notice.includesPictures(service) ? L("settings.textNotice.shownWithPictures") : L("settings.textNotice.shown"))
                            .foregroundStyle(.secondary)
                        Button(L("settings.textNotice.showAgain")) { notice.reset(service) }
                            .accessibilityLabel(L("settings.textNotice.showAgain.spoken", service.displayName))
                            .accessibilityIdentifier("settings.textNotice.showAgain.\(service.id)")
                    }
                } label: {
                    Text(verbatim: service.displayName)
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("settings.textNotice.row.\(service.id)")
            }
        } header: {
            Text(L("settings.textNotice.title"))
        } footer: {
            Text(L("settings.textNotice.footer"))
        }
    }
}

/// "Okänt pris": the services the user has ticked "Priset är okänt – jag vill fortsätta ändå"
/// for, one row each, where the yes can be taken back (`UnknownPriceConsent`). Shown in both
/// ways of working: the tick is the user's own, on this Mac.
struct UnknownPriceSection: View {
    private let consent = UnknownPriceConsent.shared

    var body: some View {
        Section {
            if consent.services.isEmpty {
                Text(L("settings.unknownPrice.none")).foregroundStyle(.secondary)
                    .accessibilityIdentifier("settings.unknownPrice.none")
            }
            ForEach(consent.services) { service in
                LabeledContent {
                    Button(L("settings.unknownPrice.revoke")) { consent.revoke(service) }
                        .accessibilityLabel(L("settings.unknownPrice.revoke.spoken", service.displayName))
                        .accessibilityIdentifier("settings.unknownPrice.revoke.\(service.id)")
                } label: {
                    Text(verbatim: service.displayName)
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("settings.unknownPrice.row.\(service.id)")
            }
        } header: {
            Text(L("settings.unknownPrice.title"))
        } footer: {
            Text(L("settings.unknownPrice.footer"))
        }
    }
}
