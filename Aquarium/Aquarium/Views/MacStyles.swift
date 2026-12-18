//  What a pointer gets that a finger and a remote don't: hover fills, the
//  selection ring, the paging chevrons on a shelf. Everything here is a no-op
//  on iOS and tvOS, so the screens can use it without a platform check.

import SwiftUI

extension View {
    /// The fill a system list row draws when the pointer rests on it — the
    /// label colour at a few percent, in a rounded rect a little larger than
    /// the content. For any row or tile that is clickable and would otherwise
    /// give no sign of it. Nothing at all where there is no pointer.
    @ViewBuilder
    func macHover(cornerRadius: CGFloat = 8, inset: CGFloat = 0) -> some View {
        #if os(macOS)
        modifier(MacHoverFill(cornerRadius: cornerRadius, inset: inset))
        #else
        self
        #endif
    }

    /// A `Menu` whose label is a control the page drew itself — a filter
    /// chip — rather than a title the system bezels. `.button` with `.plain`
    /// is the one menu style on a Mac that draws a label made of more than
    /// a title and an icon, and the indicator goes with the bezel. Nothing
    /// anywhere else, where a menu already draws its label as given.
    @ViewBuilder
    func macMenuAsLabel() -> some View {
        #if os(macOS)
        menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
        #else
        self
        #endif
    }

    /// The Mac's whole-tile hover and selection treatment for a poster, a
    /// still, a library tile: a faint fill and an accent ring under the
    /// pointer, a stronger ring when the tile is selected. See `PosterHover`.
    @ViewBuilder
    func macTileState(isSelected: Bool = false, radius: CGFloat = Theme.cornerRadius) -> some View {
        #if os(macOS)
        modifier(PosterHover(radius: radius, isSelected: isSelected))
        #else
        self
        #endif
    }
}

#if os(macOS)
struct MacHoverFill: ViewModifier {
    var cornerRadius: CGFloat
    var inset: CGFloat
    @State private var isHovering = false

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Theme.hover)
                    .padding(-inset)
                    .opacity(isHovering ? 1 : 0)
            )
            .animation(.easeOut(duration: 0.12), value: isHovering)
            .onHover { isHovering = $0 }
    }
}

/// The pointer resting on a tile, and the tile being the one selected.
///
/// The whole tile, text included, rather than the artwork alone: a Mac tile
/// is a thing you select, and the selection has to enclose the name as well
/// as the picture or the name reads as belonging to the tile above. The ring
/// is the accent colour — a white stroke, which is what this was, is invisible
/// on a light window — and it sits a few points outside the artwork rather
/// than on its edge, so it is a ring around the tile and not a border on the
/// poster. There is no scale: a lift grew past the shelf's bounds and was cut
/// off top and bottom, and a tile that changes size under the pointer moves
/// the text around it.
struct PosterHover: ViewModifier {
    var radius: CGFloat = Theme.cornerRadius
    var isSelected: Bool = false
    /// How far outside the content the ring and the fill sit.
    var inset: CGFloat = 5
    @State private var isHovering = false

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: radius + inset, style: .continuous)
                    .fill(fill)
                    .padding(-inset)
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius + inset, style: .continuous)
                    .strokeBorder(ring, lineWidth: isSelected ? 2 : 1)
                    .padding(-inset)
            )
            .animation(.easeOut(duration: 0.12), value: isHovering)
            .onHover { isHovering = $0 }
    }

    private var fill: Color {
        if isSelected { return Theme.accentSoft }
        return isHovering ? Theme.hover : .clear
    }

    private var ring: Color {
        if isSelected { return Color.accentColor }
        return isHovering ? Color.accentColor.opacity(0.45) : .clear
    }
}

/// A ‹ or › over the edge of a shelf: a circle of material with a chevron in
/// it, the way the TV app pages a row. Shown only while the pointer is over
/// the shelf, which is the caller's business.
struct ShelfPagingButton: View {
    enum Direction { case back, forward }
    var direction: Direction
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: direction == .back ? "chevron.left" : "chevron.right")
                .font(.body.weight(.semibold))
                .frame(width: 30, height: 30)
                .background(.regularMaterial, in: Circle())
                .overlay(Circle().strokeBorder(.separator, lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(direction == .back ? "Previous" : "Next")
        .accessibilityLabel(direction == .back ? "Previous" : "Next")
    }
}

/// How many cards of at least `minimum` points fit across `available` points
/// with `spacing` between them, and how wide each is when they share the
/// remainder — so a shelf ends on a whole card rather than half of one.
enum ShelfLayout {
    static func fit(available: CGFloat, minimum: CGFloat, spacing: CGFloat) -> (count: Int, width: CGFloat) {
        guard available > minimum else { return (1, max(minimum, available)) }
        let count = max(1, Int(((available + spacing) / (minimum + spacing)).rounded(.down)))
        let width = (available - spacing * CGFloat(count - 1)) / CGFloat(count)
        return (count, width.rounded(.down))
    }
}
#endif

#if os(macOS)
extension ToolbarContent {
    /// A toolbar item drawn bare on the toolbar, without the glass capsule
    /// macOS 26 puts behind each item — for the app's mark on Home, which is
    /// lettering, not a control.
    @ToolbarContentBuilder
    func macToolbarBareBackground() -> some ToolbarContent {
        if #available(macOS 26.0, *) {
            sharedBackgroundVisibility(.hidden)
        } else {
            self
        }
    }
}
#endif

#if os(macOS)
extension View {
    /// Keeps the window's title (Window menu, Mission Control) but does not
    /// draw it in the toolbar — for Home, where the wordmark stands there
    /// instead. macOS 14 has no way to do that and keeps the title.
    @ViewBuilder
    func macHidesToolbarTitle() -> some View {
        if #available(macOS 15.0, *) {
            toolbar(removing: .title)
        } else {
            self
        }
    }
}
#endif

extension View {
    /// A title kept small in the bar on iPhone and iPad. A Mac's title is
    /// the window's and has only the one size, so nothing there.
    @ViewBuilder
    func inlineNavigationTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    /// The large title on iPhone and iPad; nothing on a Mac — see
    /// `inlineNavigationTitle`.
    @ViewBuilder
    func largeNavigationTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.large)
        #else
        self
        #endif
    }
}

extension View {
    /// A list's filter field: in the navigation bar's drawer on iPhone and
    /// iPad, in the window's toolbar on a Mac.
    @ViewBuilder
    func drawerSearchable(text: Binding<String>, always: Bool, prompt: String) -> some View {
        #if os(iOS)
        searchable(text: text, placement: .navigationBarDrawer(displayMode: always ? .always : .automatic),
                   prompt: Text(prompt))
        #elseif os(macOS)
        searchable(text: text, placement: .toolbar, prompt: Text(prompt))
        #else
        searchable(text: text, prompt: Text(prompt))
        #endif
    }

    /// The number pad on iPhone and iPad; a Mac types digits on its keyboard.
    @ViewBuilder
    func numberPadKeyboard() -> some View {
        #if os(iOS)
        keyboardType(.numberPad)
        #else
        self
        #endif
    }
}
