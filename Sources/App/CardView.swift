import SwiftUI
import MyPasteCore

struct CardView: View {
    let item: ClipItem
    let index: Int
    @EnvironmentObject var model: AppModel

    static let size = CGSize(width: 232, height: 244)

    private var selected: Bool { model.selectedID == item.id }
    private var hovered: Bool { model.hoveredID == item.id }
    /// Masked identifiers (PAN, Aadhaar, cards, accounts…) never show raw in a card, so they skip the blur.
    private var concealed: Bool { item.isSensitive && item.maskedPreview == nil && !selected && model.hoveredID != item.id }

    @State private var appeared = true
    @Environment(\.selectionNamespace) private var selectionNS

    var body: some View {
        card
            .overlay(alignment: .top) { pinDrop }
            .overlay(alignment: .topLeading) { if hovered { deleteButton } }
            .overlay(alignment: .topTrailing) {
                if model.plainMode, item.hasFormatting { plainBadge } else if (hovered || selected), index < 9 { shortcutBadge }
            }
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: hovered)
            .scaleEffect(model.pulseID == item.id ? 1.06 : 1)
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 36)
            .onAppear { if !entranceShown, model.prefs.entranceAnimation, Date().timeIntervalSince(model.shownAt) < 0.4 { runEntrance() } }
            .onChange(of: model.entranceToken) { _, _ in if model.prefs.entranceAnimation { runEntrance() } }
    }

    /// Only the first screenful staggers in on open; cards scrolled into view later just appear.
    @State private var entranceShown = false

    private func runEntrance() {
        entranceShown = true
        guard index < 10 else { appeared = true; return }
        appeared = false
        withAnimation(.spring(response: 0.42, dampingFraction: 0.78).delay(Double(index) * 0.035)) { appeared = true }
    }

    private var card: some View {
        VStack(spacing: 0) {
            header
            ZStack {
                Group {
                    if let masked = item.maskedPreview { maskedView(masked) } else { preview }
                }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .blur(radius: concealed ? 9 : 0)
                if concealed {
                    Label("Sensitive", systemImage: "eye.slash.fill")
                        .font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
            .background(alignment: .bottomTrailing) { watermark }
            .overlay(alignment: .bottomLeading) { smartChip }
            .clipped()
            footer
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color(nsColor: .textBackgroundColor).opacity(0.92))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(selected && !glide ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: selected && !glide ? 3 : 1)
        )
        .overlay {
            // One ring shared across cards via matched geometry: it travels instead of jumping.
            if selected, glide, let selectionNS {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .shadow(color: Color.accentColor.opacity(0.45), radius: 8)
                    .matchedGeometryEffect(id: "selection-ring", in: selectionNS)
                    .allowsHitTesting(false)
            }
        }
        .shadow(color: .black.opacity(selected ? 0.28 : 0.12), radius: selected ? 10 : 4, y: 2)
        .scaleEffect(selected ? 1.0 : 0.97)
        .animation(.easeOut(duration: 0.12), value: selected)
        .contentShape(Rectangle())
        .onHover { model.hoveredID = $0 ? item.id : (model.hoveredID == item.id ? nil : model.hoveredID) }
        .onTapGesture(count: 2) { model.paste(item, plain: NSEvent.modifierFlags.contains(.shift)) }
        .onTapGesture { model.select(item.id) }
        .draggable(String(item.id))
        .contextMenu { CardMenu(item: item) }
    }

    private var glide: Bool { model.prefs.glideSelection }

    private var deleteButton: some View {
        Button { model.delete(item) } label: {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.black.opacity(0.75)))
                .overlay(Circle().strokeBorder(.white.opacity(0.85), lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .offset(x: -7, y: -7)
        .transition(.scale.combined(with: .opacity))
        .help("Delete (⌘⇧⌫)")
    }

    /// Top corner, so the shortcut bar along the bottom never hides it.
    private var shortcutBadge: some View {
        Text("⌘\(index + 1)")
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Capsule().fill(Color.accentColor))
            .overlay(Capsule().strokeBorder(.white.opacity(0.85), lineWidth: 1.5))
            .offset(x: 7, y: -7)
            .transition(.scale.combined(with: .opacity))
    }

    private var plainBadge: some View {
        Label("Plain text", systemImage: "textformat.size.smaller")
            .font(.system(size: 10.5, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(Color.orange))
            .overlay(Capsule().strokeBorder(.white.opacity(0.85), lineWidth: 1.5))
            .offset(x: 7, y: -7)
            .transition(.scale.combined(with: .opacity))
    }

    @ViewBuilder private var pinDrop: some View {
        if model.pinDropID == item.id {
            Image(systemName: "pin.fill")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(.white, Color.accentColor)
                .shadow(radius: 4)
                .offset(y: 70)
                .transition(.asymmetric(insertion: .offset(y: -60).combined(with: .opacity), removal: .opacity))
        }
    }

    // MARK: Header

    private var header: some View {
        let accent = item.kind == .color ? Color(hex: item.text ?? "") : Visuals.shared.accent(for: item.sourceBundleID)
        return HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(item.displayTitle ?? (item.maskedPreview != nil ? item.sensitiveLabel : nil) ?? item.kind.label).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if item.isPinned { Image(systemName: "pin.fill").font(.system(size: 10)) }
                    if item.isSnippet {
                        Text("Snippet").font(.system(size: 9, weight: .bold)).padding(.horizontal, 4).padding(.vertical, 1)
                            .background(.white.opacity(0.25), in: Capsule())
                    }
                    if item.isSensitive { Image(systemName: "lock.fill").font(.system(size: 10)) }
                }
                Text(Format.ago(item.lastUsedAt, now: model.now) + (item.displayTitle != nil ? " · \(item.kind.label)" : ""))
                    .font(.system(size: 11)).opacity(0.8).lineLimit(1)
            }
            Spacer(minLength: 4)
            Image(nsImage: Visuals.shared.icon(for: item.sourceBundleID))
                .resizable().frame(width: 30, height: 30)
                .help(item.sourceAppName ?? "")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .frame(height: 50)
        .background(LinearGradient(colors: [accent, accent.opacity(0.82)], startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    // MARK: Preview

    @ViewBuilder private var preview: some View {
        switch item.kind {
        case .image:
            AsyncThumbnail(item: item, store: model.store) { img in
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).padding(8)
            } placeholder: {
                placeholder("photo")
            }
            .overlay(alignment: .bottom) {
                // A search that matched text in the image (OCR): show where.
                if let hit = model.searchPreview(item, "ocr", text: item.ocrText, limit: 160) {
                    Text(hit).font(.system(size: 10.5)).lineLimit(2)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                        .padding(6)
                        .accessibilityIdentifier("card.ocrMatch")
                }
            }
        case .file:
            VStack(alignment: .leading, spacing: 6) {
                ForEach(item.filePaths.prefix(3), id: \.self) { path in
                    HStack(spacing: 8) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 36, height: 36)
                        VStack(alignment: .leading, spacing: 1) {
                            highlightable("file:\(path)", (path as NSString).lastPathComponent, excerpt: false)
                                .font(.system(size: 12, weight: .medium)).lineLimit(1)
                            Text((path as NSString).deletingLastPathComponent.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                                .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                    }
                }
                if item.filePaths.count > 3 {
                    Text("+\(item.filePaths.count - 3) more").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(12)
        case .color:
            VStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 10).fill(Color(hex: item.text ?? ""))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.1)))
                Text(item.text ?? "").font(.system(size: 14, weight: .medium, design: .monospaced))
            }
            .padding(12)
        case .link:
            VStack(alignment: .leading, spacing: 6) {
                if item.hasLinkImage {
                    AsyncThumbnail(item: item, store: model.store, ext: "link.png") { img in
                        Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                    } placeholder: {
                        Color.primary.opacity(0.06)
                    }
                    .frame(maxWidth: .infinity).frame(height: 96).clipped()
                }
                VStack(alignment: .leading, spacing: 4) {
                    if !item.hasLinkImage {
                        HStack(spacing: 8) {
                            AsyncThumbnail(item: item, store: model.store, ext: item.hasLinkIcon ? "icon.png" : "none", maxSide: 64) { icon in
                                Image(nsImage: icon).resizable().frame(width: 28, height: 28).clipShape(RoundedRectangle(cornerRadius: 6))
                            } placeholder: {
                                Image(systemName: "globe").font(.system(size: 22)).foregroundStyle(.secondary).frame(width: 28, height: 28)
                            }
                            Text(URL(string: item.text ?? "")?.host ?? "").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .padding(.bottom, 2)
                    }
                    if let title = item.linkTitle {
                        highlightable("title", title, excerpt: false).font(.system(size: 13, weight: .semibold)).lineLimit(item.hasLinkImage ? 2 : 3)
                    }
                    highlightable("url", item.text ?? "", excerpt: false).font(.system(size: 11)).foregroundStyle(.blue).lineLimit(item.hasLinkImage ? 2 : 6)
                }
                .padding(.horizontal, 12).padding(.top, item.hasLinkImage ? 0 : 10)
            }
        case .code:
            highlightable("text", item.text ?? "")
                .font(.system(size: 11, design: .monospaced)).padding(12)
        case .richText:
            // While a search matches its text, show the highlighted plain excerpt instead of the formatting.
            if let hit = model.searchPreview(item, "text", text: item.text) {
                Text(hit).font(.system(size: 12)).padding(12)
            } else {
                AsyncRichText(item: item, store: model.store) { Text(String((item.text ?? "").prefix(900))) }
                    .font(.system(size: 12)).padding(12)
            }
        case .email, .phone:
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: item.kind.symbol).foregroundStyle(.secondary)
                highlightable("text", item.text ?? "", excerpt: false).font(.system(size: 14, weight: .medium)).textSelection(.disabled)
            }
            .padding(12)
        case .text:
            plainText
        }
    }

    @ViewBuilder private var smartChip: some View {
        let chips = model.chips(for: item)
        if let chip = chips.first {
            Button { model.runSmart(item) } label: {
                HStack(spacing: 4) {
                    Image(systemName: chip.symbol).font(.system(size: 9.5, weight: .semibold))
                    Text(chip.label).font(.system(size: 10.5, weight: .semibold)).lineLimit(1)
                    if chips.count > 1 { Text("+\(chips.count - 1)").font(.system(size: 9.5)).opacity(0.75) }
                    if selected || hovered {
                        Text("⌘J").font(.system(size: 9.5, weight: .bold, design: .rounded))
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(.white.opacity(0.25), in: RoundedRectangle(cornerRadius: 4))
                    }
                }
                .padding(.horizontal, 7).padding(.vertical, 3)
                .foregroundStyle(.white)
                .background(Capsule().fill(Color.accentColor.opacity(0.9)))
            }
            .buttonStyle(.plain)
            .help(chip.title + " (⌘J) · ⌘K for all actions")
            .accessibilityIdentifier("card.chip")
            .padding(8)
        }
    }

    /// Large, faint source-app icon behind the preview: identity at a glance without competing with content.
    private var watermark: some View {
        Image(nsImage: Visuals.shared.icon(for: item.sourceBundleID))
            .resizable()
            .frame(width: 118, height: 118)
            .opacity(0.11)
            .saturation(0.6)
            .rotationEffect(.degrees(-12))
            .offset(x: 26, y: 30)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func maskedView(_ masked: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(item.sensitiveLabel ?? "Sensitive", systemImage: "lock.shield.fill")
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(.orange)
            Text(masked).font(.system(size: 17, weight: .semibold, design: .monospaced)).lineLimit(2)
            Text("Masked · Space to reveal").font(.system(size: 10.5)).foregroundStyle(.secondary)
        }
        .padding(12)
    }

    private var plainText: some View {
        highlightable("text", item.text ?? "").font(.system(size: 12.5)).padding(12)
            .accessibilityIdentifier("card.text")
    }

    /// `text` as usual, or while searching, the part around the match with matches highlighted.
    private func highlightable(_ field: String, _ text: String, excerpt: Bool = true) -> Text {
        if let hit = model.searchPreview(item, field, text: text, excerpt: excerpt) { return Text(hit) }
        return Text(String(text.prefix(900)))
    }

    private func placeholder(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.largeTitle).foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 4) {
            if selected, item.tags.isEmpty {
                Text(item.hasFormatting ? "↩ paste · ⇧↩ plain" : "↩ paste")
                    .font(.system(size: 10, weight: .medium)).foregroundStyle(.tertiary).lineLimit(1)
            }
            ForEach(item.tags.prefix(3), id: \.self) { tag in
                Text("#" + tag).font(.system(size: 10, weight: .medium)).lineLimit(1)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.15), in: Capsule())
            }
            Spacer(minLength: 2)
            if selected || hovered {
                Button { model.select(item.id); model.editor = .cardMenu(item.id) } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 13)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Everything you can do with this card (⌘M, or right-click)")
                .accessibilityIdentifier("card.menu")
                .transition(.opacity)
            }
            Text(Format.footer(item)).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.horizontal, 10)
        .frame(height: 26)
    }
}

/// One colour per kind of action, shared by the hint line and the ⌘M panel so a key always looks the same.
enum KeyTint {
    static let paste = Color.blue
    static let plain = Color.orange
    static let copy = Color.teal
    static let open = Color.indigo
    static let pin = Color.pink
    static let edit = Color.purple
    static let look = Color.cyan
    static let info = Color.mint
    static let actions = Color.green
    static let delete = Color.red
    static let more = Color.gray
}

/// One action on a card: shown in the right-click menu as "Title  (key)" and in the ⌘M panel with its icon.
struct CardMenuItem {
    let title: String
    var key: String? = nil
    let symbol: String
    let tint: Color
    var destructive = false
    let run: () -> Void
}

/// One description of a card's menu, rendered by the right-click menu and by the ⌘M / ⋯ panel, so the two
/// can't drift apart. A submenu's own `run` is what the panel does with it (Pin to… opens the pin picker).
indirect enum CardMenuEntry {
    case action(CardMenuItem)
    case submenu(CardMenuItem, [CardMenuEntry])
    case separator
}

extension AppModel {
    func cardMenu(for item: ClipItem) -> [CardMenuEntry] {
        var out: [CardMenuEntry] = [
            .action(.init(title: "Paste", key: "↩", symbol: "doc.on.clipboard", tint: KeyTint.paste) { self.paste(item) }),
            .action(.init(title: "Paste as Plain Text", key: "⇧↩", symbol: "textformat", tint: KeyTint.plain) { self.paste(item, plain: true) }),
            .action(.init(title: "Copy", key: "⌘C", symbol: "doc.on.doc", tint: KeyTint.copy) { self.onCopy?(item, false) }),
            .action(.init(title: "Copy as Plain Text", key: "⌥⌘C", symbol: "doc.plaintext", tint: KeyTint.copy) { self.onCopy?(item, true) }),
        ]
        if item.kind == .link || item.kind == .file {
            out.append(.action(.init(title: item.kind == .link ? "Open Link" : "Show in Finder", key: "⌘O",
                                     symbol: "arrow.up.right.square", tint: KeyTint.open) { self.onOpen?(item) }))
        }
        out.append(.separator)
        var boards: [CardMenuEntry] = pinboards.map { board in
            .action(.init(title: (item.pinboardIDs.contains(board.id) ? "✓ " : "") + board.name, symbol: "circle.fill", tint: KeyTint.pin) {
                self.togglePin(item, board: board.id)
            })
        }
        if !pinboards.isEmpty { boards.append(.separator) }
        boards.append(.action(.init(title: "New Pinboard…", key: "⌘N", symbol: "plus", tint: KeyTint.pin) { self.editor = .newBoard(pinItem: item.id) }))
        out.append(.submenu(.init(title: "Pin to…", key: "⌘⇧P", symbol: "pin.fill", tint: KeyTint.pin) { self.editor = .pinPicker(item.id) }, boards))
        if item.isPinned { out.append(.action(.init(title: "Unpin from All", symbol: "pin.slash", tint: KeyTint.pin) { self.unpinAll(item) })) }
        out.append(.action(.init(title: "Tags…", key: "⌘T", symbol: "number", tint: KeyTint.edit) { self.editor = .tags(item.id) }))
        out.append(.action(.init(title: "Rename…", key: "⌘R", symbol: "pencil", tint: KeyTint.edit) { self.editor = .rename(item.id) }))
        if item.kind != .image && item.kind != .file {
            out.append(.action(.init(title: "Edit Text…", key: "⌘E", symbol: "square.and.pencil", tint: KeyTint.edit) { self.editor = .editText(item.id) }))
        }
        out.append(.separator)
        out.append(.action(.init(title: "Quick Look", key: "Space", symbol: "eye", tint: KeyTint.look) { self.selectedID = item.id; self.quickLookID = item.id }))
        out.append(.action(.init(title: "Info", key: "⌘I", symbol: "info.circle", tint: KeyTint.info) { self.editor = .info(item.id) }))
        if item.text != nil, item.kind != .image, item.kind != .file {
            out.append(.action(.init(title: "Actions…", key: "⌘K", symbol: "wand.and.stars", tint: KeyTint.actions) { self.editor = .actions(item.id) }))
        }
        out.append(.separator)
        out.append(.action(.init(title: "Delete", key: "⌘⇧⌫", symbol: "trash", tint: KeyTint.delete, destructive: true) { self.delete(item) }))
        return out
    }
}

/// The right-click menu.
struct CardMenu: View {
    let item: ClipItem
    @EnvironmentObject var model: AppModel

    var body: some View { CardMenuEntries(entries: model.cardMenu(for: item)) }
}

private struct CardMenuEntries: View {
    let entries: [CardMenuEntry]

    var body: some View {
        ForEach(entries.indices, id: \.self) { i in
            switch entries[i] {
            case .action(let a):
                Button(a.key.map { "\(a.title)  (\($0))" } ?? a.title, role: a.destructive ? .destructive : nil, action: a.run)
            case .submenu(let a, let kids):
                Menu(a.key.map { "\(a.title)  (\($0))" } ?? a.title) { CardMenuEntries(entries: kids) }
            case .separator: Divider()
            }
        }
    }
}

private struct SelectionNamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    var selectionNamespace: Namespace.ID? {
        get { self[SelectionNamespaceKey.self] }
        set { self[SelectionNamespaceKey.self] = newValue }
    }
}
