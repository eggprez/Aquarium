//  Settings → Audio → Equalizer.
//
//  One page: the switch and what it covers; the equalizer itself — the curve
//  and a slider for every band, with presets — which is there from the
//  moment the switch goes on; the profiles and the ways to bring one in; and
//  under those the level and each filter as a row that opens into its
//  numbers. A phone
//  and an iPad push it from the Audio page; a Mac shows it as a sheet over
//  the Settings window, which has no stack to push onto.

#if !os(tvOS)
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct EqualizerSettingsPage: View {
    private typealias Copy = SettingsCopy

    @State private var importing = false
    @State private var notice: String?
    @State private var open: Set<UUID> = []
    @State private var confirmsDelete = false

    private var eq: Equalizer { .shared }

    var body: some View {
        @Bindable var eq = eq
        Form {
            Section {
                Toggle(Copy.equalizer.name ?? "", isOn: $eq.isOn)
                    .accessibilityIdentifier(TestID.Settings.equalizerOn)
                Toggle(Copy.equalizerMusicOnly.name ?? "", isOn: $eq.musicOnly)
                    .accessibilityIdentifier(TestID.Settings.equalizerMusicOnly)
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    Text(Copy.equalizer.text)
                    Text(Copy.equalizerMusicOnly.text)
                }
            }

            if let profile = eq.selected {
                EqualizerBandsSection(profile: profile) { notice = $0 }
            }

            Section {
                if eq.profiles.isEmpty {
                    Text("No profiles yet")
                        .foregroundStyle(Theme.textDim)
                        .accessibilityIdentifier(TestID.Settings.equalizerEmpty)
                } else {
                    Picker(Copy.equalizerProfiles.name ?? "", selection: $eq.selectedID) {
                        ForEach(eq.profiles) { profile in
                            Text(profile.name)
                                .accessibilityIdentifier(TestID.Settings.option(TestID.Settings.equalizerProfile, TestID.key(profile.name)))
                                .tag(Optional(profile.id))
                        }
                    }
                    .accessibilityIdentifier(TestID.Settings.equalizerProfile)
                }
                Button("Import from File…") { importing = true }
                    .accessibilityIdentifier(TestID.Settings.equalizerImport)
                Button("Paste Profile") { paste() }
                    .accessibilityIdentifier(TestID.Settings.equalizerPaste)
                Button("New Profile") {
                    if eq.addEmpty() != nil {
                        open = []
                    } else {
                        notice = "That is as many profiles as the equalizer keeps. Delete one first."
                    }
                }
                .accessibilityIdentifier(TestID.Settings.equalizerNew)
            } header: {
                Text("Profiles")
            } footer: {
                Text(Copy.equalizerProfiles.text)
            }

            if let profile = eq.selected {
                EqualizerProfileSections(profile: profile, open: $open, confirmsDelete: $confirmsDelete)
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .text]) { result in
            switch result {
            case .success(let url): importFile(url)
            case .failure(let error): notice = error.localizedDescription
            }
        }
        .alert("Equalizer", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(notice ?? "")
        }
        .confirmationDialog(
            "Delete “\(eq.selected?.name ?? "")”?", isPresented: $confirmsDelete, titleVisibility: .visible
        ) {
            Button("Delete Profile", role: .destructive) {
                if let id = eq.selectedID { eq.remove(id) }
            }
        }
        .testAnchor(TestID.Settings.pageRoot("equalizer"))
    }

    private func paste() {
        #if os(macOS)
        let text = NSPasteboard.general.string(forType: .string)
        #else
        let text = UIPasteboard.general.string
        #endif
        guard let text, !text.isEmpty else {
            notice = "Nothing to paste. Copy a profile's text first."
            return
        }
        take(text, name: "Pasted Profile")
    }

    private func importFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= EQLimits.maxTextBytes else {
            notice = EQProfileText.Failure.tooLong.message
            return
        }
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            notice = "That file could not be read."
            return
        }
        take(text, name: EQProfileText.name(fromFile: url.lastPathComponent))
    }

    private func take(_ text: String, name: String) {
        do {
            guard let result = try eq.importProfile(text: text, name: name) else {
                notice = "That is as many profiles as the equalizer keeps. Delete one first."
                return
            }
            open = []
            if result.skipped > 0 {
                notice = "Imported “\(result.profile.name)”. \(result.skipped) filter\(result.skipped == 1 ? " was" : "s were") left out: only peaks and shelves are used, up to \(EQLimits.maxFilters)."
            }
        } catch let failure as EQProfileText.Failure {
            notice = failure.message
        } catch {
            notice = error.localizedDescription
        }
    }
}

/// The equalizer to move: the curve, a slider for every filter of the
/// profile in use (ten bands, for one made here), presets and a way back
/// to flat.
private struct EqualizerBandsSection: View {
    private typealias Copy = SettingsCopy

    let profile: EQProfile
    let say: (String) -> Void

    private var eq: Equalizer { .shared }

    var body: some View {
        Section {
            EqualizerCurve(profile: profile)
                .frame(height: 150)
                .listRowInsets(EdgeInsets(top: 10, leading: 8, bottom: 6, trailing: 8))
            EqualizerBandSliders(profile: profile)
                .listRowInsets(EdgeInsets(top: 8, leading: 6, bottom: 8, trailing: 6))
            Menu {
                ForEach(EQPreset.allCases) { preset in
                    Button(preset.title) {
                        if eq.apply(preset, to: profile.id) == nil {
                            say("That is as many profiles as the equalizer keeps. Delete one first.")
                        }
                    }
                    .accessibilityIdentifier(TestID.Settings.equalizerPreset(preset.rawValue))
                }
            } label: {
                // The whole row opens it, not the word alone.
                Text("Presets")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier(TestID.Settings.equalizerPresets)
            Button("Reset to Flat") { eq.flatten(profile.id) }
                .disabled(profile.filters.allSatisfy { $0.gain == 0 })
                .accessibilityIdentifier(TestID.Settings.equalizerReset)
        } header: {
            Text(profile.name)
        } footer: {
            Text(profile.isBands
                 ? Copy.equalizerBands.text
                 : Copy.equalizerBands.text + " A preset is added as a profile of its own, leaving this one as it is.")
        }
    }
}

/// A slider for each filter, side by side, bass to treble as they are
/// listed. Past ten or so they scroll sideways.
private struct EqualizerBandSliders: View {
    let profile: EQProfile

    private static let height: CGFloat = 190
    private static let narrowest: CGFloat = 30

    var body: some View {
        GeometryReader { box in
            let count = max(1, profile.filters.count)
            let width = max(Self.narrowest, box.size.width / CGFloat(count))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(Array(profile.filters.enumerated()), id: \.element.id) { index, filter in
                        EqualizerBandSlider(profileID: profile.id, filter: filter, index: index)
                            .frame(width: width)
                    }
                }
            }
            .scrollDisabled(width * CGFloat(count) <= box.size.width + 0.5)
        }
        .frame(height: Self.height)
    }
}

/// One band: its gain above, a track to drag, its frequency below.
private struct EqualizerBandSlider: View {
    let profileID: UUID
    let filter: EQFilter
    let index: Int

    private var gain: Double { filter.clamped.gain }
    private var space: String { "equalizer.band.\(index)" }

    private func set(_ gain: Double) {
        let id = profileID, filterID = filter.id
        let value = min(max((gain / EQBands.step).rounded() * EQBands.step, -EQBands.reach), EQBands.reach)
        Equalizer.shared.update(id) { profile in
            guard let i = profile.filters.firstIndex(where: { $0.id == filterID }) else { return }
            profile.filters[i].gain = value
            if value != 0 { profile.filters[i].isOn = true }
        }
    }

    /// "+3", "−2.5", "0".
    private var short: String {
        let rounded = (gain * 10).rounded() / 10
        return rounded == 0 ? "0" : "\(rounded > 0 ? "+" : "−")\(EQFormat.plain(abs(rounded)))"
    }

    var body: some View {
        VStack(spacing: 4) {
            Text(short)
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(gain == 0 ? Theme.textDim : Theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            GeometryReader { box in
                let h = box.size.height, mid = h / 2
                let shown = min(max(gain, -EQBands.reach), EQBands.reach)
                let y = mid - CGFloat(shown / EQBands.reach) * (mid - 9)
                ZStack {
                    Capsule().fill(Theme.border).frame(width: 4)
                    Rectangle().fill(Theme.textDim.opacity(0.6)).frame(width: 12, height: 1)
                    Capsule().fill(Theme.accent)
                        .frame(width: 4, height: max(0, abs(y - mid)))
                        .position(x: box.size.width / 2, y: (y + mid) / 2)
                    // The knob is what is grabbed, with room for a finger
                    // round it. Anywhere else on the band the page scrolls,
                    // so passing over the bands never moves one.
                    Circle().fill(filter.isOn ? Theme.accent : Theme.textDim)
                        .frame(width: 20, height: 20)
                        .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
                        .frame(width: min(44, box.size.width), height: 44)
                        .contentShape(Rectangle())
                        .highPriorityGesture(
                            DragGesture(minimumDistance: 0, coordinateSpace: .named(space)).onChanged { drag in
                                set(Double((mid - drag.location.y) / (mid - 9)) * EQBands.reach)
                            }
                        )
                        .simultaneousGesture(TapGesture(count: 2).onEnded { set(0) })
                        .position(x: box.size.width / 2, y: y)
                }
                .frame(width: box.size.width, height: h)
                .coordinateSpace(name: space)
            }
            Text(EQBands.short(filter.clamped.frequency))
                .font(.caption2)
                .foregroundStyle(Theme.textDim)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .accessibilityElement()
        .accessibilityLabel(EQFormat.frequency(filter.clamped.frequency))
        .accessibilityValue(EQFormat.gain(gain))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: set(gain + 1)
            case .decrement: set(gain - 1)
            @unknown default: break
            }
        }
        .accessibilityIdentifier(TestID.Settings.equalizerBand(index))
    }
}

/// The chosen profile's finer points: its name and level, its filters, and
/// what can be done with the whole of it.
private struct EqualizerProfileSections: View {
    private typealias Copy = SettingsCopy

    let profile: EQProfile
    @Binding var open: Set<UUID>
    @Binding var confirmsDelete: Bool

    private var eq: Equalizer { .shared }

    private func bind<T>(_ path: WritableKeyPath<EQProfile, T>) -> Binding<T> {
        let id = profile.id
        return Binding(
            get: { profile[keyPath: path] },
            set: { value in Equalizer.shared.update(id) { $0[keyPath: path] = value } })
    }

    private func bind<T>(_ filter: EQFilter, _ path: WritableKeyPath<EQFilter, T>) -> Binding<T> {
        let id = profile.id, filterID = filter.id
        return Binding(
            get: { filter[keyPath: path] },
            set: { value in
                Equalizer.shared.update(id) { profile in
                    guard let i = profile.filters.firstIndex(where: { $0.id == filterID }) else { return }
                    profile.filters[i][keyPath: path] = value
                }
            })
    }

    var body: some View {
        let peak = EQMath.peak(profile)
        Section {
            TextField("Name", text: bind(\.name))
                .accessibilityIdentifier(TestID.Settings.equalizerName)
            Toggle(Copy.equalizerAutoLevel.name ?? "", isOn: bind(\.autoPreamp))
                .accessibilityIdentifier(TestID.Settings.equalizerAutoLevel)
            if profile.autoPreamp {
                LabeledContent(Copy.equalizerPreamp.name ?? "") {
                    Text(EQFormat.gain(profile.clampedPreamp))
                        .monospacedDigit()
                        .accessibilityIdentifier(TestID.Settings.value(TestID.Settings.equalizerPreamp))
                }
            } else {
                LabeledContent {
                    Slider(value: bind(\.preamp), in: EQLimits.preamp, step: 0.1)
                        .accessibilityIdentifier(TestID.Settings.equalizerPreamp)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Copy.equalizerPreamp.name ?? "")
                        Text(EQFormat.gain(profile.clampedPreamp))
                            .font(.caption)
                            .foregroundStyle(Theme.textDim)
                            .monospacedDigit()
                            .accessibilityIdentifier(TestID.Settings.value(TestID.Settings.equalizerPreamp))
                    }
                }
            }
            if !profile.autoPreamp, peak > 0.05 {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Louder than the recording by \(EQFormat.gain(peak).dropFirst()) at its peak, so loud tracks can distort.",
                          systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(Theme.warn)
                        .accessibilityIdentifier(TestID.Settings.equalizerClipWarning)
                    Button("Set Preamp to \(EQFormat.gain(EQMath.safePreamp(profile)))") {
                        let safe = EQMath.safePreamp(profile)
                        eq.update(profile.id) { $0.preamp = safe }
                    }
                    .accessibilityIdentifier(TestID.Settings.equalizerFitPreamp)
                }
            }
        } header: {
            Text("Level")
        } footer: {
            Text(Copy.equalizerAutoLevel.text)
        }

        Section {
            ForEach(Array(profile.filters.enumerated()), id: \.element.id) { index, filter in
                DisclosureGroup(isExpanded: Binding(
                    get: { open.contains(filter.id) },
                    set: { if $0 { open.insert(filter.id) } else { open.remove(filter.id) } })
                ) {
                    Toggle("On", isOn: bind(filter, \.isOn))
                        .accessibilityIdentifier(TestID.Settings.equalizerFilterOn(index))
                    Picker("Type", selection: bind(filter, \.kind)) {
                        ForEach(EQFilter.Kind.allCases, id: \.self) { kind in
                            Text(kind.title)
                                .accessibilityIdentifier(TestID.Settings.option(TestID.Settings.equalizerFilterKind(index), kind.rawValue))
                                .tag(kind)
                        }
                    }
                    .accessibilityIdentifier(TestID.Settings.equalizerFilterKind(index))
                    LabeledContent("Frequency (Hz)") {
                        TextField("Hz", value: bind(filter, \.frequency), format: .number.precision(.fractionLength(0...1)))
                            .multilineTextAlignment(.trailing)
                            .numberPad()
                            .accessibilityIdentifier(TestID.Settings.equalizerFilterFrequency(index))
                    }
                    LabeledContent {
                        Slider(value: bind(filter, \.gain), in: EQLimits.gain, step: 0.1)
                            .accessibilityIdentifier(TestID.Settings.equalizerFilterGain(index))
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Gain")
                            Text(EQFormat.gain(filter.clamped.gain))
                                .font(.caption)
                                .foregroundStyle(Theme.textDim)
                                .monospacedDigit()
                                .accessibilityIdentifier(TestID.Settings.value(TestID.Settings.equalizerFilterGain(index)))
                        }
                    }
                    LabeledContent("Q") {
                        TextField("Q", value: bind(filter, \.q), format: .number.precision(.fractionLength(0...3)))
                            .multilineTextAlignment(.trailing)
                            .numberPad()
                            .accessibilityIdentifier(TestID.Settings.equalizerFilterQ(index))
                    }
                    Button("Remove Filter", role: .destructive) {
                        let filterID = filter.id
                        eq.update(profile.id) { $0.filters.removeAll { $0.id == filterID } }
                    }
                    .accessibilityIdentifier(TestID.Settings.equalizerFilterRemove(index))
                } label: {
                    Text(filter.summary)
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(filter.isOn ? Theme.text : Theme.textDim)
                        .accessibilityIdentifier(TestID.Settings.equalizerFilter(index))
                }
            }
            Button("Add Filter") {
                let filter = EQFilter()
                eq.update(profile.id) { $0.filters.append(filter) }
                open.insert(filter.id)
            }
            .disabled(profile.filters.count >= EQLimits.maxFilters)
            .accessibilityIdentifier(TestID.Settings.equalizerAddFilter)
        } header: {
            Text("Filters")
        }

        Section {
            ShareLink("Export Profile", item: EQProfileText.export(profile),
                      subject: Text(profile.name), preview: SharePreview(profile.name))
                .accessibilityIdentifier(TestID.Settings.equalizerExport)
            Button("Delete Profile", role: .destructive) { confirmsDelete = true }
                .accessibilityIdentifier(TestID.Settings.equalizerDelete)
        }
    }
}

private extension View {
    /// A keyboard of numbers, with a point, where there is a keyboard.
    @ViewBuilder
    func numberPad() -> some View {
        #if os(iOS)
        keyboardType(.decimalPad)
        #else
        frame(maxWidth: 90)
        #endif
    }
}

/// What a profile does to the sound, drawn: quiet to loud up the side, bass
/// to treble along the bottom.
struct EqualizerCurve: View {
    let profile: EQProfile

    private static let marks: [(Double, String)] = [(100, "100"), (1000, "1k"), (10_000, "10k")]

    /// How many dB the graph shows either side of zero: 12, or more in
    /// sixes when the profile reaches further.
    static func reach(_ gains: [Double]) -> Double {
        let most = gains.map(abs).max() ?? 0
        return min(36, max(12, (most / 6).rounded(.up) * 6))
    }

    var body: some View {
        let frequencies = EQMath.frequencies(count: 160)
        let gains = EQMath.response(profile, at: frequencies)
        let reach = Self.reach(gains)
        Canvas { context, size in
            let low = log10(EQLimits.frequency.lowerBound), span = log10(EQLimits.frequency.upperBound) - low
            func x(_ hz: Double) -> CGFloat { size.width * CGFloat((log10(hz) - low) / span) }
            func y(_ db: Double) -> CGFloat { size.height * CGFloat(0.5 - db / (2 * reach)) }

            for (hz, name) in Self.marks {
                var line = Path()
                line.move(to: CGPoint(x: x(hz), y: 0))
                line.addLine(to: CGPoint(x: x(hz), y: size.height))
                context.stroke(line, with: .color(Theme.border), lineWidth: 1)
                context.draw(Text(name).font(.caption2).foregroundStyle(Theme.textDim),
                             at: CGPoint(x: x(hz) + 4, y: size.height - 2), anchor: .bottomLeading)
            }
            for db in [-reach / 2, reach / 2] {
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y(db)))
                line.addLine(to: CGPoint(x: size.width, y: y(db)))
                context.stroke(line, with: .color(Theme.border), style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
                context.draw(Text(EQFormat.gain(db)).font(.caption2).foregroundStyle(Theme.textDim),
                             at: CGPoint(x: 2, y: y(db) - 1), anchor: .bottomLeading)
            }
            var zero = Path()
            zero.move(to: CGPoint(x: 0, y: y(0)))
            zero.addLine(to: CGPoint(x: size.width, y: y(0)))
            context.stroke(zero, with: .color(Theme.textDim.opacity(0.7)), lineWidth: 1)

            var curve = Path()
            for (i, hz) in frequencies.enumerated() {
                let point = CGPoint(x: x(hz), y: y(min(max(gains[i], -reach), reach)))
                if i == 0 { curve.move(to: point) } else { curve.addLine(to: point) }
            }
            var fill = curve
            fill.addLine(to: CGPoint(x: size.width, y: y(0)))
            fill.addLine(to: CGPoint(x: 0, y: y(0)))
            fill.closeSubpath()
            context.fill(fill, with: .color(Theme.accent.opacity(0.14)))
            context.stroke(curve, with: .color(Theme.accent), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
        }
        .accessibilityElement()
        .accessibilityLabel("Frequency response")
        .accessibilityValue(Self.spoken(profile))
        .accessibilityIdentifier(TestID.Settings.equalizerCurve)
    }

    /// The curve in words, for VoiceOver and for the tests.
    static func spoken(_ profile: EQProfile) -> String {
        let on = profile.activeFilters.count
        return "\(on) filter\(on == 1 ? "" : "s"), preamp \(EQFormat.gain(profile.clampedPreamp)), peak \(EQFormat.gain(EQMath.peak(profile)))"
    }
}

#if os(macOS)
/// The Mac's Audio tab: the switch, what it covers, the profile, and a
/// button for everything else.
struct MacEqualizerSection: View {
    private typealias Copy = SettingsCopy

    @State private var editing = false

    var body: some View {
        @Bindable var eq = Equalizer.shared
        Section {
            Toggle(isOn: $eq.isOn) { MacSettingLabel(Copy.equalizer) }
                .accessibilityIdentifier(TestID.Settings.equalizerOn)
                .help(Copy.equalizer.text)
            Toggle(isOn: $eq.musicOnly) { MacSettingLabel(Copy.equalizerMusicOnly) }
                .accessibilityIdentifier(TestID.Settings.equalizerMusicOnly)
                .help(Copy.equalizerMusicOnly.text)
            LabeledContent(Copy.equalizerProfiles.name ?? "") {
                HStack {
                    Text(eq.selected?.name ?? "None")
                        .foregroundStyle(Theme.textDim)
                    Button("Adjust…") { editing = true }
                        .accessibilityIdentifier(TestID.Settings.equalizer)
                }
            }
        } header: {
            Text("Equalizer")
        } footer: {
            MacSettingFooter(Copy.equalizer, Copy.equalizerMusicOnly)
        }
        // Switched on, the equalizer itself comes up to be moved.
        .onChange(of: eq.isOn) { _, on in if on, !Equalizer.shared.isHeld { editing = true } }
        .sheet(isPresented: $editing) {
            VStack(spacing: 0) {
                EqualizerSettingsPage()
                Divider()
                HStack {
                    Spacer()
                    Button("Done") { editing = false }
                        .keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier(TestID.Settings.equalizerDone)
                }
                .padding(12)
            }
            .frame(width: 560, height: 700)
        }
    }
}
#endif
#endif
