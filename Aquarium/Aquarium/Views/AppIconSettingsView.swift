//  Settings → App Icon: the icon on the Home Screen, picked from a shelf.
//
//  Every icon is an Icon Composer document in `App Icons/` — Liquid Glass on
//  iOS 26 and later, with the light, dark and tinted looks the system asks for,
//  flattened by Xcode for earlier releases — and each alternate is listed in
//  ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES for the iPhone SDKs. The tiles
//  here are pictures of them from `App Icon Previews` in the asset catalog,
//  because an app icon can't be loaded as an image by name.
//  Tools/IconGenerator/app_icons.py writes all of it, and the list of them
//  in AppIconCatalog.swift.
//
//  Seasonal icons are offered only from a month before their holiday to a
//  month after (see Core/Holidays.swift), on an "In Season" shelf at the top;
//  one still on the Home Screen when its window closes goes back to the
//  original the next time the app comes forward.
//
//  iOS says so itself, with an alert, whenever the icon changes; there is no
//  sanctioned way round that and nothing here tries.
//
//  On a Mac the same shelves pick the Dock icon. A Mac app can only change
//  its icon while it runs (`NSApplication.applicationIconImage`), so the
//  choice is kept here and put back at every launch; Finder, Launchpad and the
//  Dock with the app closed keep showing the original (MANUAL).

import SwiftUI
#if os(macOS)
import AppKit
#endif

#if os(iOS) || os(macOS)
struct AppIconChoice: Identifiable, Hashable {
    /// The alternate icon's name, or nil for the primary.
    let iconName: String?
    let title: String
    let blurb: String
    /// The holiday a seasonal icon belongs to; nil for one offered all year.
    var holiday: Holiday? = nil

    var id: String { iconName ?? "AppIcon" }
    var preview: String { (iconName ?? "AppIcon").replacingOccurrences(of: "AppIcon", with: "IconPreview") }

    static let classic = AppIconChoice(iconName: nil, title: "Aquarium", blurb: "The original")

    /// The shelves on show now: whatever is in season, then the year-round ones.
    static var shelves: [(title: String, icons: [AppIconChoice])] {
        let now = Date.now
        let inSeason = seasonal
            .compactMap { icon in icon.holiday?.window(around: now).map { (icon, $0) } }
            .sorted { $0.1.upperBound < $1.1.upperBound }
            .map(\.0)
        return (inSeason.isEmpty ? [] : [("In Season", inSeason)]) + yearRound
    }

    // `yearRound` and `seasonal` are in AppIconCatalog.swift, generated with
    // the icons.

    static var all: [AppIconChoice] { yearRound.flatMap(\.icons) + seasonal }

    /// The last day this icon is offered, for a seasonal one in season.
    var lastDay: Date? {
        holiday?.window(around: .now).map { $0.upperBound.addingTimeInterval(-86400) }
    }

    /// A seasonal icon left on the Home Screen after its window closes goes
    /// back to the original.
    @MainActor static func retireOutOfSeason() {
        guard supportsAlternates,
              let holiday = current.holiday, holiday.window() == nil else { return }
        Task { try? await apply(nil) }
    }

    /// The icon the Home Screen (or, on a Mac, the Dock) shows now.
    @MainActor static var current: AppIconChoice {
        named(currentName)
    }

    /// The choice with this alternate name; the original for nil or a name
    /// no longer in the catalog.
    static func named(_ name: String?) -> AppIconChoice {
        all.first { $0.iconName == name } ?? classic
    }

    #if os(iOS)
    @MainActor static var supportsAlternates: Bool { UIApplication.shared.supportsAlternateIcons }
    @MainActor private static var currentName: String? { UIApplication.shared.alternateIconName }

    @MainActor static func apply(_ name: String?) async throws {
        try await UIApplication.shared.setAlternateIconName(name)
    }
    #else
    @MainActor static var supportsAlternates: Bool { true }
    @MainActor private static var currentName: String? { MacDockIcon.saved() }

    /// Kept, then shown in the Dock at once.
    @MainActor static func apply(_ name: String?) async throws {
        MacDockIcon.save(name)
        MacDockIcon.show(name)
    }
    #endif
}

#if os(macOS)
/// The Dock icon a Mac person picked: kept in defaults, drawn from the
/// shelf's preview into a Mac icon's canvas, and put up again at launch.
enum MacDockIcon {
    static let key = "mac_dock_icon"

    static func saved(_ defaults: UserDefaults = .standard) -> String? {
        defaults.string(forKey: key)
    }

    /// The original is kept as no value, so a later default is followed.
    static func save(_ name: String?, _ defaults: UserDefaults = .standard) {
        if let name { defaults.set(name, forKey: key) } else { defaults.removeObject(forKey: key) }
    }

    /// At launch: the kept icon back in the Dock, and a seasonal one whose
    /// season has ended retired.
    @MainActor static func restore() {
        show(saved())
        AppIconChoice.retireOutOfSeason()
    }

    /// Puts the icon in the Dock; nil (or a name no longer in the catalog)
    /// gives the bundle's own icon back.
    @MainActor static func show(_ name: String?) {
        let choice = AppIconChoice.named(name)
        NSApp.applicationIconImage = choice.iconName == nil ? nil : image(for: choice)
    }

    /// The share of a Mac icon's canvas its rounded square fills (824 of
    /// 1024 in Apple's template); the rest is the margin every Dock icon has.
    static let shapeShare: CGFloat = 824.0 / 1024.0

    /// The preview drawn centred in a 512-point canvas with a Mac icon's
    /// margin, so it sits in the Dock the size of its neighbours.
    static func image(for choice: AppIconChoice, side: CGFloat = 512) -> NSImage? {
        guard let preview = NSImage(named: choice.preview) else { return nil }
        let inset = side * (1 - shapeShare) / 2
        return NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            preview.draw(in: rect.insetBy(dx: inset, dy: inset))
            return true
        }
    }
}
#endif

struct AppIconSettingsView: View {
    @State private var current = AppIconChoice.current
    @State private var failure: String?

    private let columns = [GridItem(.adaptive(minimum: 100, maximum: 140), spacing: 12, alignment: .top)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                ForEach(AppIconChoice.shelves, id: \.title) { shelf in
                    VStack(alignment: .leading, spacing: 12) {
                        Text(shelf.title)
                            .font(.headline)
                            .foregroundStyle(Theme.text)
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
                            ForEach(shelf.icons) { icon in
                                tile(icon)
                            }
                        }
                    }
                    .testAnchor(TestID.AppIconSettings.shelf(TestID.key(shelf.title)))
                }
                Text("Holiday icons appear a month before the day and stay a month after.")
                    .font(.footnote)
                    .foregroundStyle(Theme.textDim)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
        .background(Theme.background)
        .testAnchor(TestID.AppIconSettings.root)
        .screenTitle("App Icon")
        .paletteBar()
        .alert("Couldn't change the icon", isPresented: .init(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    private func tile(_ icon: AppIconChoice) -> some View {
        let isCurrent = icon == current
        return Button {
            choose(icon)
        } label: {
            VStack(spacing: 8) {
                Image(icon.preview)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 72, height: 72)
                    .overlay(alignment: .bottomTrailing) {
                        if isCurrent {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.title3)
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, Theme.accent)
                                .offset(x: 6, y: 6)
                        }
                    }
                VStack(spacing: 2) {
                    Text(icon.title)
                        .font(.subheadline.weight(isCurrent ? .semibold : .regular))
                        .foregroundStyle(Theme.text)
                    Text(icon.blurb)
                        .font(.caption2)
                        .foregroundStyle(Theme.textDim)
                    if let lastDay = icon.lastDay {
                        Text("Until \(lastDay.formatted(.dateTime.month(.abbreviated).day()))")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(Theme.accent)
                    }
                }
                .multilineTextAlignment(.center)
                .lineLimit(2)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(icon.title), \(icon.blurb)")
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .accessibilityIdentifier(TestID.AppIconSettings.icon(icon.id))
    }

    private func choose(_ icon: AppIconChoice) {
        guard icon != current, AppIconChoice.supportsAlternates else { return }
        let previous = current
        current = icon
        Task {
            do {
                try await AppIconChoice.apply(icon.iconName)
            } catch {
                current = previous
                failure = error.localizedDescription
            }
        }
    }
}

#if os(macOS)
/// The shelves in a sheet over Settings, with a way out.
struct MacDockIconSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            AppIconSettingsView()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                            .accessibilityIdentifier(TestID.AppIconSettings.done)
                    }
                }
        }
        .frame(minWidth: 620, idealWidth: 680, minHeight: 520, idealHeight: 640)
    }
}
#endif
#endif
