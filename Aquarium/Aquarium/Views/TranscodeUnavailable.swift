//  "Transcode Not Available": how a converted choice looks while the server
//  won't make it for this account.
//
//  The choice stays where it is, greyed out and unable to be picked, and the
//  words are said once beside it: on the row itself where there is one row
//  (a button, a switch, a stepper), and once at the head of the greyed rows
//  where there are several (a menu of qualities, a picker's list), since the
//  same three words on six rows in a row is clutter. Original, and anything
//  else that needs no conversion, is left alone. Which switch a choice
//  depends on is `TranscodeRights`; the answer, and how it is kept fresh, is
//  `TranscodeAccess`. Every view here reads that, so a page that is open
//  changes when the answer does.

import SwiftUI

/// The words on a line of their own inside a menu: a row that can't be
/// pressed, which a menu draws greyed out and VoiceOver reads as dimmed.
struct TranscodeUnavailableMenuLine: View {
    var id: String = TestID.Transcode.menuLine

    var body: some View {
        Button(TranscodeRights.unavailable) {}
            .disabled(true)
            .accessibilityIdentifier(id)
    }
}

/// The words under a control on a page: small and dim.
struct TranscodeUnavailableCaption: View {
    var id: String = TestID.Transcode.caption

    var body: some View {
        Text(TranscodeRights.unavailable)
            #if os(tvOS)
            .font(.callout)
            #else
            .font(.footnote)
            #endif
            .foregroundStyle(Theme.textDim)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier(id)
    }
}

/// Under Download quality in Settings, for an account the server won't let
/// download: the words, and whose switch it is.
struct DownloadUnavailableCaption: View {
    var id: String = TestID.Transcode.settingsDownloadRefused

    var body: some View {
        Text("\(TranscodeRights.downloadUnavailable). \(TranscodeRights.downloadRefusedNote)")
            .font(.footnote)
            .foregroundStyle(Theme.textDim)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier(id)
    }
}

/// A button's own words with "Transcode Not Available" under them, for a
/// single action that is the server converting.
struct TranscodeUnavailableLabel: View {
    let title: String

    var body: some View {
        VStack(spacing: 1) {
            Text(title)
            Text(TranscodeRights.unavailable)
                #if os(tvOS)
                .font(.caption)
                #else
                .font(.caption2)
                #endif
        }
        .accessibilityElement(children: .combine)
    }
}

/// "Download Not Available", on a line of its own inside a menu, for an
/// account the server won't let download: the same greyed-out row the
/// transcode words get, with words of its own, since converting is not
/// what is refused.
struct DownloadUnavailableMenuLine: View {
    var id: String = TestID.Transcode.downloadMenuLine

    var body: some View {
        Button(TranscodeRights.downloadUnavailable) {}
            .disabled(true)
            .accessibilityIdentifier(id)
    }
}

/// A run of choices, some of which are the server converting. With the
/// rights, every one as given. Without, the ones that need none first, then
/// the words, then the rest greyed out.
///
/// `downloads`: the choices are downloads, which an account may be refused
/// altogether. Then every one is greyed out, under "Download Not Available".
///
/// For a `Menu`'s buttons. A `Picker`'s options take `transcodeGated`
/// instead, since a picker draws only what carries a tag.
struct TranscodeGatedChoices<Choice: Identifiable, Row: View>: View {
    let choices: [Choice]
    /// Whether a choice is the server converting video.
    let converts: (Choice) -> Bool
    var lineId: String = TestID.Transcode.menuLine
    var downloads = false
    var downloadLineId: String = TestID.Transcode.downloadMenuLine
    @ViewBuilder let row: (Choice) -> Row

    var body: some View {
        let rights = TranscodeAccess.shared.rights
        if downloads, !rights.downloads {
            DownloadUnavailableMenuLine(id: downloadLineId)
            ForEach(choices) { row($0).disabled(true) }
        } else if rights.video {
            ForEach(choices) { row($0) }
        } else {
            ForEach(choices.filter { !converts($0) }) { row($0) }
            if choices.contains(where: converts) {
                TranscodeUnavailableMenuLine(id: lineId)
                ForEach(choices.filter(converts)) { row($0).disabled(true) }
            }
        }
    }
}

extension View {
    /// An option of a `Picker` that is the server converting: unable to be
    /// picked, and so greyed out, while `unavailable`.
    func transcodeGated(_ unavailable: Bool) -> some View {
        selectionDisabled(unavailable)
    }

    /// Keep `TranscodeAccess` fresh while this page is showing: asked as it
    /// opens, then every `TranscodeAccess.watch` seconds (a minute) until it
    /// closes. `slowly`, for the shell that is always showing, is every five
    /// of those: enough for the Download menu every card carries.
    func watchesTranscodeRights(slowly: Bool = false) -> some View {
        task {
            while !Task.isCancelled {
                await TranscodeAccess.shared.refresh()
                try? await Task.sleep(for: .seconds(TranscodeAccess.watch * (slowly ? 5 : 1)))
            }
        }
    }
}

/// The two quality settings as their pickers show them: what is used, which
/// is what was chosen unless the server won't convert video for this
/// account, and then the original. While it won't, nothing is written: the
/// one choice left is the one showing, and what the person had chosen is
/// still theirs when the server allows it again.
@MainActor
enum TranscodeChoice {
    /// Auto, or the rung kept in `defaultBitrate`; Original without the rights.
    static var streamingQuality: Binding<PlayerModel.QualitySelection> {
        Binding(
            get: {
                let prefs = Preferences.shared
                return streamingQuality(adaptive: prefs.adaptiveQuality, bitrate: prefs.defaultBitrate,
                                        rights: TranscodeAccess.shared.rights)
            },
            set: { selection in
                guard TranscodeAccess.shared.rights.streamingQualityChoices else { return }
                let prefs = Preferences.shared
                if case .stream(let bitrate) = selection {
                    prefs.adaptiveQuality = false
                    prefs.defaultBitrate = bitrate
                } else {
                    prefs.adaptiveQuality = true
                    prefs.defaultBitrate = nil
                }
            }
        )
    }

    nonisolated static func streamingQuality(adaptive: Bool, bitrate: Int?, rights: TranscodeRights) -> PlayerModel.QualitySelection {
        guard rights.streamingQualityChoices else { return .stream(nil) }
        return adaptive ? .auto : .stream(bitrate)
    }

    /// The download quality's label; Original's without the rights.
    static var downloadQuality: Binding<String> {
        Binding(
            get: { TranscodeAccess.shared.rights.downloadQuality(wanted: Preferences.shared.downloadQuality) },
            set: { label in
                guard TranscodeAccess.shared.rights.convertedDownloads else { return }
                Preferences.shared.downloadQuality = label
            }
        )
    }
}
