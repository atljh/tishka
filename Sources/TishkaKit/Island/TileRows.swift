import SwiftUI
import TishkaCore

/// The sessions and cards, one row each, under a one-line summary.
struct TilesView: View {
    var summary: String
    var tiles: [Tile]
    var ctx: IslandContext
    /// Offscreen: the row to draw as if the pointer were on it.
    var hovered: String?
    @Environment(\.ink) private var ink

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !summary.isEmpty {
                Text(verbatim: summary)
                    .font(.island(10.5, .semibold)).tracking(0.6).textCase(.uppercase)
                    .foregroundStyle(ink.tertiary)
                    .lineLimit(1)
                    .padding(.horizontal, Dim.pad)
                    .frame(height: 22, alignment: .center)
                    .accessibilityAddTraits(.isHeader)
            }
            ForEach(Array(tiles.enumerated()), id: \.element.id) { index, tile in
                TileRow(tile: tile, ctx: ctx, forcedHover: hovered == tile.id)
                    .transition(.content(index))
            }
        }
    }
}

struct TileRow: View {
    var tile: Tile
    var ctx: IslandContext
    var forcedHover = false
    @Held private var pointerOn = false
    @Environment(\.ink) private var ink

    private var hovering: Bool { pointerOn || forcedHover }

    var body: some View {
        let tint = ink.color(tile.tint)
        Button { ctx.send(.openTile(tile.id)) } label: {
            HStack(spacing: 10) {
                mark(tint).frame(width: 16, height: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: tile.title)
                        .font(.island(13, .semibold)).foregroundStyle(ink.primary).lineLimit(1)
                    if let second {
                        Text(verbatim: second)
                            .font(.island(11)).foregroundStyle(ink.secondary).lineLimit(1)
                    }
                }
                .frame(minWidth: 150, maxWidth: .infinity, alignment: .leading)
                // The status keeps its words unless that would squeeze the title out.
                Text(verbatim: tile.status)
                    .font(.island(11.5, .medium)).monospacedDigit()
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .layoutPriority(1)
                // Room for the × that the overlay below draws.
                if hovering, tile.dismissible { Color.clear.frame(width: 18, height: 18) }
            }
            .padding(.horizontal, Dim.rowBleed)
            .frame(height: Dim.row - 4)
            // At rest with nothing to report: there, and no more than that.
            .opacity(tile.kind == .idle && !hovering && !ink.strong ? 0.55 : 1)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(hovering ? ink.hover : .clear))
            .overlay {
                if tile.emphasized {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(tint.opacity(ink.strong ? 0.9 : 0.5), lineWidth: 1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(BareButtonStyle())
        .overlay(alignment: .trailing) {
            if hovering, tile.dismissible {
                Button { ctx.send(.dismissTile(tile.id)) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(ink.secondary)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(ink.fill))
                        .contentShape(Circle())
                }
                .buttonStyle(BareButtonStyle())
                .padding(.trailing, Dim.rowBleed)
                .help(tr("Dismiss", "Убрать"))
                .accessibilityHidden(true)   // offered as an action on the row instead: it needs no pointer
                .transition(.opacity)
            }
        }
        .padding(.horizontal, Dim.pad - Dim.rowBleed)
        .frame(height: Dim.row)
        .onHover { pointerOn = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .help(Text(verbatim: [tile.title, tile.subtitle, tile.activity].compactMap { $0 }.joined(separator: " · ")))
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text(verbatim: [tile.title, second, tile.status].compactMap { $0 }.joined(separator: ", ")))
        .accessibilityAction { ctx.send(.openTile(tile.id)) }
        .accessibilityActions {
            if tile.dismissible { Button(tr("Dismiss", "Убрать")) { ctx.send(.dismissTile(tile.id)) } }
        }
    }

    /// The project, then what the session is doing: one grey line under the title.
    private var second: String? {
        let parts = [tile.subtitle, tile.activity].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    @ViewBuilder private func mark(_ tint: Color) -> some View {
        switch tile.mark {
        case .dot(let hue):
            Circle().fill(Ink.project(hue: hue)).frame(width: 8, height: 8)
        case .icon(let icon):
            Image(systemName: icon.symbol).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(tint)
        }
    }
}

/// How to talk to him, as key caps: only what is switched on and allowed. What does not fit is
/// left out whole, the least needed first, rather than cut mid-word.
struct HintRow: View {
    var handsFree: Bool
    var ctx: IslandContext
    @Environment(\.ink) private var ink

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(chat: true, dictation: true)
            row(chat: false, dictation: true)
            row(chat: false, dictation: false)
        }
        .font(.island(11)).foregroundStyle(ink.tertiary)
        .lineLimit(1)
        .padding(.horizontal, Dim.pad)
        .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: Self.spoken(handsFree: handsFree, ctx: ctx)))
    }

    /// The row for VoiceOver: the key caps are pictures, so the keys are named in words.
    static func spoken(handsFree: Bool, ctx: IslandContext) -> String {
        var parts = [tr("Click the island to chat", "Нажмите на остров, чтобы открыть чат")]
        if ctx.hints.handsFree {
            parts.append(handsFree ? tr("Shift Command Space stops listening", "Shift Command Пробел выключает режим без рук")
                                   : tr("Shift Command Space turns hands-free on", "Shift Command Пробел включает режим без рук"))
        }
        if ctx.hints.dictation, ctx.settings.dictation {
            parts.append(ctx.settings.dictationKey == "rightOption" ? tr("Hold the right Option key to dictate, or press it twice", "Удерживайте правый Option для диктовки или нажмите его дважды")
                                                           : tr("Hold fn to dictate, or press it twice", "Удерживайте fn для диктовки или нажмите её дважды"))
        }
        return parts.joined(separator: ". ")
    }

    private func row(chat: Bool, dictation: Bool) -> some View {
        HStack(spacing: 14) {
            if chat || !ctx.hints.handsFree { Text(verbatim: tr("Click to chat", "Чат по клику")) }
            if ctx.hints.handsFree {
                HStack(spacing: 3) {
                    if handsFree {
                        Circle().fill(ink.color(.listening)).frame(width: 5, height: 5).padding(.trailing, 2)
                    }
                    KeyCap("⇧"); KeyCap("⌘"); KeyCap(tr("Space", "Пробел"))
                    Text(verbatim: handsFree ? tr("stops listening", "не слушать") : tr("hands-free", "без рук"))
                        .foregroundStyle(handsFree ? ink.color(.listening) : ink.tertiary)
                        .padding(.leading, 3)
                }
            }
            if dictation, ctx.hints.dictation, ctx.settings.dictation {
                HStack(spacing: 3) {
                    KeyCap(ctx.settings.dictationKey == "rightOption" ? tr("right ⌥", "правый ⌥") : "fn")
                    Text(verbatim: tr("hold to dictate", "диктовка")).padding(.leading, 3)
                }
            }
        }
        .fixedSize()
    }
}
