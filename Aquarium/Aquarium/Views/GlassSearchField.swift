//  GlassSearchField.swift
//  Aquarium
//
//  The one search field the phone and iPad pages draw for themselves:
//  Search, Music, Downloaded music, Audiobooks, and a film or TV library.
//
//  A capsule of the same Liquid Glass as the bar's buttons (`barButtonDisc`)
//  and the tab bar, so it reads as part of the bar's glass and not as a grey
//  pill on the page. Before iOS 26 it is the material the discs fall back to.
//
//  Pinned with `glassSearchBar`, which draws no band of its own: the page
//  fades out under it into the page's own colour, with no blur (the system's
//  soft scroll edge blurs, so it is turned off). Search's old blur is gone with it (2026-12-13):
//  no other page had one.

import SwiftUI

#if os(iOS) || os(macOS)
struct GlassSearchField: View {
    @Binding var term: String
    let prompt: String
    @FocusState.Binding var isFocused: Bool
    /// Accessibility identifiers for the field and its clear button.
    let fieldID: String
    let clearID: String
    /// Cancel beside the field while it is in use, which empties it and puts
    /// the keyboard away: the pages where the field swaps the page for its
    /// results (Music, Audiobooks, a library). Nil on Search, which is only
    /// results and is left by its back button.
    var cancelID: String? = nil
    var height: CGFloat = 44
    var onSubmit: () -> Void = {}

    private var isInUse: Bool { isFocused || !term.isEmpty }

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Theme.textDim)
                TextField(prompt, text: $term)
                    .focused($isFocused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .onSubmit(onSubmit)
                    .accessibilityIdentifier(fieldID)
                if !term.isEmpty {
                    Button {
                        term = ""
                        isFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Theme.textDim)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear")
                    .accessibilityIdentifier(clearID)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: height)
            .glassCapsule()
            .onTapGesture { isFocused = true }
            if let cancelID, isInUse {
                Button("Cancel") {
                    term = ""
                    isFocused = false
                }
                .foregroundStyle(Theme.accent)
                .transition(.move(edge: .trailing).combined(with: .opacity))
                .accessibilityIdentifier(cancelID)
            }
        }
        .animation(.easeOut(duration: 0.2), value: isInUse)
    }
}

extension View {
    /// The capsule of glass the search field sits in — see `barButtonDisc`.
    @ViewBuilder
    func glassCapsule() -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            glassEffect(.regular.interactive(), in: Capsule())
                .contentShape(Capsule())
        } else {
            background(.thinMaterial, in: Capsule())
                .contentShape(Capsule())
        }
    }

    /// Pins `bar` over the top of the page with no band of its own: the page
    /// fades out under it into the page's colour, from the top of the screen
    /// to just past the bar. No blur, on any iOS: iOS 26's own scroll edge is
    /// turned off, because even its soft style blurs what passes under it,
    /// and option A was a fade without one (2026-12-13).
    func glassSearchBar<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            bar()
                .background(alignment: .top) {
                    // The page's colour behind the bar, so nothing shows
                    // between its glass, then a short fade past its foot.
                    VStack(spacing: 0) {
                        Theme.background
                        LinearGradient(colors: [Theme.background, Theme.background.opacity(0)],
                                       startPoint: .top, endPoint: .bottom)
                            .frame(height: GlassSearchBar.fade)
                    }
                    .padding(.bottom, -GlassSearchBar.fade)
                    .ignoresSafeArea(edges: [.top, .horizontal])
                    .allowsHitTesting(false)
                }
        }
        .noSystemScrollEdge()
    }

    @ViewBuilder
    fileprivate func noSystemScrollEdge() -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            scrollEdgeEffectHidden(true, for: .top)
        } else {
            self
        }
    }
}

enum GlassSearchBar {
    /// How far past the bar's foot the page's fade reaches.
    static let fade: CGFloat = 16
}
#endif
