import SwiftUI
import TishkaCore

/// What is being dictated, as it is read: the last lines of it, in grey, because the words may still change. They leave
/// with the dictation, for the app it is meant for.
struct DictationView: View {
    var dictation: DictationSnapshot
    var ctx: IslandContext
    @Environment(\.ink) private var ink
    /// Three lines.
    private static let maxHeight: CGFloat = 51

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: dictation.text.isEmpty ? tr("Speak…", "Говорите…") : dictation.text)
                .font(.island(14)).foregroundStyle(dictation.text.isEmpty ? ink.tertiary : ink.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, maxHeight: Self.maxHeight, alignment: .bottomLeading)
                .clipped()
                .fixedSize(horizontal: false, vertical: true)   // as tall as the words, not as tall as allowed
            if dictation.stays {
                HStack(spacing: 3) {
                    KeyCap(ctx.settings.dictationKey == "rightOption" ? tr("right ⌥", "правый ⌥") : "fn")
                    Text(verbatim: tr("types it", "вставить")).padding(.leading, 3).padding(.trailing, 11)
                    KeyCap("esc")
                    Text(verbatim: tr("drops it", "отменить")).padding(.leading, 3)
                }
                .font(.island(11)).foregroundStyle(ink.tertiary)
            }
        }
        .padding(.horizontal, Dim.pad)
        .accessibilityElement(children: .combine)
    }
}
