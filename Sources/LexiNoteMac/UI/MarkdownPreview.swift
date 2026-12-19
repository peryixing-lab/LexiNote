import SwiftUI
import AppKit

// MARK: - Inline rendering

struct InlineStyle {
    var size: CGFloat
    var bold: Bool = false
    var italic: Bool = false
    var strike: Bool = false
    var highlight: Bool = false
    var muted: Bool = false
}

private extension View {
    @ViewBuilder
    func lexiSelectableText(_ enabled: Bool) -> some View {
        if enabled {
            self.textSelection(.enabled)
        } else {
            self
        }
    }
}

struct MarkdownInlineText: View {
    @Environment(\.lexiPalette) private var palette
    let inlines: [MDInline]
    let size: CGFloat
    var color: Color? = nil
    var bold: Bool = false
    var lineSpacing: CGFloat = 0
    var alignment: TextAlignment = .leading
    var struck: Bool = false
    var allowTextSelection: Bool = true

    var body: some View {
        if MarkdownInlineBuilder.containsMath(inlines) {
            InlineMathRichText(
                inlines: inlines,
                size: size,
                palette: palette,
                baseColor: color ?? palette.textPrimary,
                useSecondaryForMath: color == palette.textSecondary || struck,
                bold: bold,
                lineSpacing: lineSpacing,
                alignment: alignment,
                struck: struck,
                allowTextSelection: allowTextSelection
            )
        } else {
            let attributed = MarkdownInlineBuilder.build(inlines, size: size, palette: palette,
                                                         baseColor: color ?? palette.textPrimary, bold: bold, struck: struck)
            Text(attributed)
                .lineSpacing(lineSpacing)
                .multilineTextAlignment(alignment)
                .lexiSelectableText(allowTextSelection)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct InlineMathRichText: View {
    @ObservedObject private var mathService = LexiMathService.shared
    let inlines: [MDInline]
    let size: CGFloat
    let palette: ThemePalette
    let baseColor: Color
    let useSecondaryForMath: Bool
    let bold: Bool
    let lineSpacing: CGFloat
    let alignment: TextAlignment
    let struck: Bool
    var allowTextSelection: Bool = true

    var body: some View {
        let _ = mathService.revision
        let segments = MarkdownInlineBuilder.buildSegments(
            inlines,
            size: size,
            palette: palette,
            baseColor: baseColor,
            bold: bold,
            struck: struck
        )
        let composed = segments.reduce(Text("")) { partial, segment in
            switch segment {
            case .attributed(let attr):
                return partial + Text(attr)
            case .math(let formula, let style):
                let colorHex = (style.muted || useSecondaryForMath) ? palette.textSecondaryHex : palette.textPrimaryHex
                switch mathService.lookup(latex: formula, displayMode: false, fontSize: style.size, colorHex: colorHex) {
                case .ready(let bitmap):
                    return partial + Text(Image(nsImage: bitmap.image)).baselineOffset(-bitmap.descent)
                case .pending:
                    var run = AttributedString(" \(LatexRenderer.unicode(formula)) ")
                    run.font = .system(size: style.size + 1, design: .serif).italic()
                    run.foregroundColor = palette.textSecondary
                    return partial + Text(run)
                case .failed:
                    var run = AttributedString(" \(LatexRenderer.unicode(formula)) ")
                    run.font = .system(size: max(11, style.size - 0.5), design: .monospaced)
                    run.foregroundColor = palette.error
                    return partial + Text(run)
                }
            }
        }
        composed
            .lineSpacing(lineSpacing)
            .multilineTextAlignment(alignment)
            .lexiSelectableText(allowTextSelection)
            .fixedSize(horizontal: false, vertical: true)
    }
}

enum MarkdownInlineSegment {
    case attributed(AttributedString)
    case math(String, InlineStyle)
}

enum MarkdownInlineBuilder {
    static func containsMath(_ inlines: [MDInline]) -> Bool {
        for inline in inlines {
            switch inline {
            case .math:
                return true
            case .bold(let c), .italic(let c), .strike(let c), .highlight(let c), .link(let c, _):
                if containsMath(c) { return true }
            default:
                continue
            }
        }
        return false
    }

    static func build(_ inlines: [MDInline], size: CGFloat, palette: ThemePalette,
                      baseColor: Color, bold: Bool = false, struck: Bool = false) -> AttributedString {
        var result = AttributedString()
        var style = InlineStyle(size: size, bold: bold, strike: struck)
        append(inlines, style: &style, palette: palette, baseColor: baseColor, into: &result)
        return result
    }

    static func buildSegments(_ inlines: [MDInline], size: CGFloat, palette: ThemePalette,
                              baseColor: Color, bold: Bool = false, struck: Bool = false) -> [MarkdownInlineSegment] {
        var segments: [MarkdownInlineSegment] = []
        var buffer = AttributedString()
        var style = InlineStyle(size: size, bold: bold, strike: struck)
        appendSegments(inlines, style: &style, palette: palette, baseColor: baseColor, buffer: &buffer, into: &segments)
        if !buffer.characters.isEmpty {
            segments.append(.attributed(buffer))
        }
        return segments
    }

    private static func appendSegments(_ inlines: [MDInline], style: inout InlineStyle, palette: ThemePalette,
                                       baseColor: Color, buffer: inout AttributedString, into segments: inout [MarkdownInlineSegment]) {
        for inline in inlines {
            if case .math(let value) = inline {
                if !buffer.characters.isEmpty {
                    segments.append(.attributed(buffer))
                    buffer = AttributedString()
                }
                segments.append(.math(value, style))
                continue
            }
            switch inline {
            case .bold(let children):
                var next = style
                next.bold = true
                appendSegments(children, style: &next, palette: palette, baseColor: baseColor, buffer: &buffer, into: &segments)
            case .italic(let children):
                var next = style
                next.italic = true
                appendSegments(children, style: &next, palette: palette, baseColor: baseColor, buffer: &buffer, into: &segments)
            case .strike(let children):
                var next = style
                next.strike = true
                appendSegments(children, style: &next, palette: palette, baseColor: baseColor, buffer: &buffer, into: &segments)
            case .highlight(let children):
                var next = style
                next.highlight = true
                appendSegments(children, style: &next, palette: palette, baseColor: baseColor, buffer: &buffer, into: &segments)
            default:
                append([inline], style: &style, palette: palette, baseColor: baseColor, into: &buffer)
            }
        }
    }

    private static func font(for style: InlineStyle, design: Font.Design = .default) -> Font {
        var font = Font.system(size: style.size, weight: style.bold ? .bold : .regular, design: design)
        if style.italic { font = font.italic() }
        return font
    }

    private static func append(_ inlines: [MDInline], style: inout InlineStyle, palette: ThemePalette,
                               baseColor: Color, into result: inout AttributedString) {
        for inline in inlines {
            switch inline {
            case .text(let value):
                var run = AttributedString(value)
                run.font = font(for: style)
                run.foregroundColor = style.muted ? palette.textSecondary : baseColor
                if style.strike { run.strikethroughStyle = .single }
                if style.highlight { run.backgroundColor = palette.brandSoft }
                result.append(run)
            case .bold(let children):
                var next = style
                next.bold = true
                append(children, style: &next, palette: palette, baseColor: baseColor, into: &result)
            case .italic(let children):
                var next = style
                next.italic = true
                append(children, style: &next, palette: palette, baseColor: baseColor, into: &result)
            case .strike(let children):
                var next = style
                next.strike = true
                append(children, style: &next, palette: palette, baseColor: baseColor, into: &result)
            case .highlight(let children):
                var next = style
                next.highlight = true
                append(children, style: &next, palette: palette, baseColor: baseColor, into: &result)
            case .code(let value):
                var run = AttributedString(value)
                run.font = .system(size: max(11, style.size - 1.5), design: .monospaced)
                run.foregroundColor = palette.textPrimary
                run.backgroundColor = palette.softSurface
                result.append(run)
            case .link(let label, let url):
                var inner = AttributedString()
                var next = style
                next.bold = style.bold
                append(label, style: &next, palette: palette, baseColor: palette.brandInk, into: &inner)
                if let parsed = URL(string: url) {
                    inner.link = parsed
                }
                inner.foregroundColor = palette.brandInk
                inner.underlineStyle = .single
                result.append(inner)
            case .wiki(let target, let anchor, let label):
                var inner = AttributedString()
                var next = style
                next.bold = style.bold
                append([.text(label)], style: &next, palette: palette, baseColor: palette.brandInk, into: &inner)
                var components = URLComponents()
                components.scheme = "lexi"
                components.host = "note"
                var items = [URLQueryItem(name: "target", value: target)]
                if let anchor { items.append(URLQueryItem(name: "anchor", value: anchor)) }
                components.queryItems = items
                if let url = components.url { inner.link = url }
                inner.foregroundColor = palette.brandInk
                result.append(inner)
            case .math(let value):
                let converted = LatexRenderer.unicode(value)
                var run = AttributedString(" \(converted) ")
                run.font = .system(size: style.size + 1, design: .serif).italic()
                run.foregroundColor = palette.textPrimary
                result.append(run)
            case .tag(let value):
                var run = AttributedString("#\(value)")
                run.font = .system(size: style.size - 0.5, weight: .medium)
                run.foregroundColor = palette.brandInk
                result.append(run)
            case .footnoteRef(let id):
                var run = AttributedString("[\(id)]")
                run.font = .system(size: max(10, style.size - 3), weight: .semibold)
                run.baselineOffset = 4
                run.foregroundColor = palette.brandInk
                result.append(run)
            case .lineBreak:
                var run = AttributedString("\n")
                run.font = font(for: style)
                result.append(run)
            }
        }
    }
}

// MARK: - Code highlighting

enum CodeHighlighter {
    static func highlight(_ code: String, language: String, palette: ThemePalette, size: CGFloat = 12.5) -> AttributedString {
        let baseFont = Font.system(size: size, design: .monospaced)
        let ns = code as NSString
        let length = ns.length
        var marked = [Bool](repeating: false, count: length)
        var tokens: [(NSRange, Color)] = []

        func add(_ pattern: String, _ color: Color, options: NSRegularExpression.Options = []) {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return }
            regex.enumerateMatches(in: code, range: NSRange(location: 0, length: length)) { match, _, _ in
                guard let match else { return }
                let range = match.range
                guard range.length > 0 else { return }
                let upper = min(NSMaxRange(range), length)
                guard range.location < upper else { return }
                for index in range.location..<upper where marked[index] { return }
                for index in range.location..<upper { marked[index] = true }
                tokens.append((range, color))
            }
        }

        let lang = language.lowercased()
        if ["swift", "ts", "typescript", "js", "javascript", "java", "kt", "c", "cpp", "go", "rust", "rs", "objc", "python", "py", "json", "yaml", "yml", "sh", "bash", "zsh", "sql", "html", "css"].contains(lang) {
            add("//[^\\n]*", palette.textSecondary.opacity(0.85))
            add("/\\*[\\s\\S]*?\\*/", palette.textSecondary.opacity(0.85))
            add("#[^\\n]*", palette.textSecondary.opacity(0.85))
            add("\"(?:[^\"\\\\]|\\\\.)*\"", palette.success)
            add("'(?:[^'\\\\]|\\\\.)*'", palette.success)
            add("`(?:[^`\\\\]|\\\\.)*`", palette.success)
            let keywords = "\\b(func|function|let|var|const|if|else|for|while|return|class|struct|enum|protocol|extension|import|from|export|default|switch|case|break|continue|guard|async|await|try|catch|throw|throws|public|private|internal|static|final|override|init|deinit|self|super|nil|None|NoneType|true|false|True|False|null|undefined|new|this|void|int|float|double|string|boolean|any|type|interface|package|module|where|in|of|as|is|not|and|or|lambda|def|elif|pass|with|yield|raise|except|finally|global|nonlocal|assert|del)\\b"
            add(keywords, palette.brand)
            add("\\b[0-9]+(?:\\.[0-9]+)?\\b", palette.warning)
        } else {
            add("\"[^\"\\n]*\"", palette.success)
            add("'[^'\\n]*'", palette.success)
            add("(?m)^\\s*#[^\\n]*", palette.textSecondary.opacity(0.85))
            add("\\\\[A-Za-z]+", palette.brand)
        }

        var result = AttributedString()
        var cursor = 0
        for token in tokens.sorted(by: { $0.0.location < $1.0.location }) {
            if token.0.location > cursor {
                var run = AttributedString(ns.substring(with: NSRange(location: cursor, length: token.0.location - cursor)))
                run.font = baseFont
                run.foregroundColor = palette.textPrimary
                result.append(run)
            }
            if token.0.location >= cursor {
                var run = AttributedString(ns.substring(with: token.0))
                run.font = baseFont
                run.foregroundColor = token.1
                result.append(run)
                cursor = NSMaxRange(token.0)
            }
        }
        if cursor < length {
            var run = AttributedString(ns.substring(from: cursor))
            run.font = baseFont
            run.foregroundColor = palette.textPrimary
            result.append(run)
        }
        if result.characters.isEmpty {
            var run = AttributedString(code)
            run.font = baseFont
            run.foregroundColor = palette.textPrimary
            result.append(run)
        }
        return result
    }
}

// MARK: - Preview

struct MarkdownPreview: View {
    @Environment(\.lexiPalette) private var palette
    let blocks: [MDBlock]
    let note: Note
    let fontSize: CGFloat
    let vaultURL: URL?
    var jumpTarget: String? = nil
    var showsEmptyHint: Bool = true
    var onOpenTarget: (String) -> Void = { _ in }
    var onToggleTodo: (Int) -> Void = { _ in }
    var onOpenExternal: (URL) -> Void = { url in
        if MarkdownParser.isSafeExternalURL(url) {
            NSWorkspace.shared.open(url)
        }
    }
    var liveEditing: Bool = false
    var onEditBlock: ((Int) -> Void)? = nil
    var previewProvider: ((String, String?) -> LinkTargetPreview)? = nil
    var documentHeader: AnyView? = nil
    var limitContentWidth: Bool = true

    @State private var copiedBlock: String?
    @State private var inlinePreviewTarget: LinkTargetPreview?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    if let documentHeader {
                        documentHeader
                    }
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if blocks.isEmpty {
                            if showsEmptyHint {
                                emptyHint
                            }
                        } else {
                            ForEach(blocks) { block in
                                LiveBlockContainer(palette: palette,
                                                   onEdit: liveEditing ? { onEditBlock?(block.line) } : nil) {
                                    BlockView(block: block, note: note, fontSize: fontSize, vaultURL: vaultURL,
                                              copiedBlock: $copiedBlock,
                                              onOpenTarget: onOpenTarget, onToggleTodo: onToggleTodo,
                                              previewProvider: previewProvider)
                                }
                                .id(blockAnchor(block))
                            }
                        }
                        if let previewProvider, !note.wikiLinks.isEmpty {
                            MarkdownWikiLinksQuickBar(links: note.wikiLinks,
                                                      previewProvider: previewProvider,
                                                      onOpenTarget: onOpenTarget)
                                .padding(.top, 8)
                        }
                        Color.clear.frame(height: 36)
                    }
                    .padding(.horizontal, 56)
                    .padding(.top, 10)
                    .padding(.bottom, 28)
                    .frame(maxWidth: limitContentWidth ? Metrics.contentMaxWidth + 112 : .infinity, alignment: .center)
                    .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .scrollIndicators(.automatic)
            .onChange(of: jumpTarget) { _, target in
                guard let target else { return }
                withAnimation(.easeInOut(duration: 0.22)) {
                    proxy.scrollTo(target, anchor: .top)
                }
            }
            .popover(item: $inlinePreviewTarget, arrowEdge: .bottom) { preview in
                LinkPreviewCard(preview: preview, onOpen: {
                    inlinePreviewTarget = nil
                    let full = preview.anchor.isEmpty ? preview.targetName : "\(preview.targetName)#\(preview.anchor)"
                    onOpenTarget(full)
                }, onDismiss: {
                    inlinePreviewTarget = nil
                })
            }
            .environment(\.openURL, OpenURLAction { url in
                if url.scheme == "lexi" {
                    let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
                    if let target = components?.queryItems?.first(where: { $0.name == "target" })?.value {
                        let anchor = components?.queryItems?.first(where: { $0.name == "anchor" })?.value
                        if NSEvent.modifierFlags.contains(.option), let previewProvider {
                            inlinePreviewTarget = previewProvider(target, anchor)
                        } else {
                            let full = (anchor?.isEmpty == false) ? "\(target)#\(anchor!)" : target
                            onOpenTarget(full)
                        }
                    }
                    return .handled
                }
                guard MarkdownParser.isSafeExternalURL(url) else {
                    return .handled
                }
                onOpenExternal(url)
                return .handled
            })
        }
    }

    private var emptyHint: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("从一个想法开始。")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(palette.textPrimary)
            Text("支持 Markdown、`#标签` 与 [[双向链接]]；用 $公式$ 或 $$块级公式$$ 记录推导。")
                .font(.system(size: 13))
                .foregroundStyle(palette.textSecondary)
                .lineSpacing(4)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(palette.softSurface.opacity(palette.isDark ? 0.55 : 0.7))
        )
    }

    private func blockAnchor(_ block: MDBlock) -> String {
        if case .heading(let level, _, let line) = block.kind {
            return "h-\(line)-\(level)"
        }
        return block.id
    }
}

struct MarkdownWikiLinksQuickBar: View {
    @Environment(\.lexiPalette) private var palette
    let links: [WikiLink]
    let previewProvider: (String, String?) -> LinkTargetPreview
    let onOpenTarget: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "link")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.brand)
                Text("文内双链 · \(links.count)")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.textSecondary)
                Text("悬停或点击预览 · Option+点击正文链接同样有效")
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.textSecondary.opacity(0.75))
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 260), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(Array(links.enumerated()), id: \.offset) { _, link in
                    MarkdownWikiLinkChip(link: link,
                                         previewProvider: { previewProvider(link.target, link.anchor) },
                                         onOpen: {
                                             let full = (link.anchor?.isEmpty == false) ? "\(link.target)#\(link.anchor!)" : link.target
                                             onOpenTarget(full)
                                         })
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(palette.softSurface.opacity(palette.isDark ? 0.45 : 0.72))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(palette.workspaceLine.opacity(0.7), lineWidth: 0.6)
        )
    }
}

struct MarkdownWikiLinkChip: View {
    @Environment(\.lexiPalette) private var palette
    let link: WikiLink
    let previewProvider: () -> LinkTargetPreview
    let onOpen: () -> Void
    @State private var showPreview = false

    var body: some View {
        let preview = previewProvider()
        Button {
            showPreview.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: preview.exists ? "doc.text" : "plus.circle")
                    .font(.system(size: 10))
                    .foregroundStyle(preview.exists ? palette.brand : palette.warning)
                Text(link.label)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(preview.exists ? palette.brandInk : palette.textSecondary)
                    .lineLimit(1)
                if let anchor = link.anchor, !anchor.isEmpty {
                    Text("#\(anchor)")
                        .font(.system(size: 10))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "eye")
                    .font(.system(size: 9.5))
                    .foregroundStyle(palette.textSecondary.opacity(0.8))
            }
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(palette.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(palette.workspaceLine.opacity(0.75), lineWidth: 0.6)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(LinkHoverPreviewModifier(previewProvider: previewProvider,
                                           arrowEdge: .top,
                                           onOpen: onOpen,
                                           isPresented: $showPreview))
        .onTapGesture(count: 2) {
            showPreview = false
            onOpen()
        }
    }
}

struct BlockView: View {
    @Environment(\.lexiPalette) private var palette
    let block: MDBlock
    let note: Note
    let fontSize: CGFloat
    let vaultURL: URL?
    @Binding var copiedBlock: String?
    let onOpenTarget: (String) -> Void
    let onToggleTodo: (Int) -> Void
    var previewProvider: ((String, String?) -> LinkTargetPreview)? = nil
    var allowTextSelection: Bool = true

    private var scale: CGFloat { fontSize / 16 }
    private var bodySize: CGFloat { fontSize }
    private var lineSpacing: CGFloat { fontSize * 0.48 }

    var body: some View {
        switch block.kind {
        case .heading(let level, let content, let line):
            let sizes: [CGFloat] = [30, 23, 18.5, 16, 15, 14]
            let size = sizes[min(max(level - 1, 0), sizes.count - 1)] * max(0.8, scale)
            MarkdownInlineText(inlines: content, size: size, bold: true, lineSpacing: 3, allowTextSelection: allowTextSelection)
                .padding(.top, level == 1 ? 12 : 8)
                .padding(.bottom, 1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .id("h-\(line)-\(level)")

        case .paragraph(let content):
            MarkdownInlineText(inlines: content, size: bodySize, lineSpacing: lineSpacing, allowTextSelection: allowTextSelection)
                .frame(maxWidth: .infinity, alignment: .leading)

        case .list(let items):
            VStack(alignment: .leading, spacing: 5) {
                ForEach(items) { item in
                    ListRow(item: item, fontSize: bodySize, onToggle: onToggleTodo, allowTextSelection: allowTextSelection)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

        case .quote(let inner, let callout):
            if let callout {
                CalloutView(callout: callout, blocks: inner, fontSize: bodySize, allowTextSelection: allowTextSelection)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(inner) { child in
                        if case .paragraph(let content) = child.kind {
                            MarkdownInlineText(inlines: content, size: max(13, bodySize - 2),
                                               color: palette.textSecondary, lineSpacing: 4.5,
                                               allowTextSelection: allowTextSelection)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(palette.brandSoft.opacity(palette.isDark ? 0.28 : 0.62))
                )
            }

        case .code(let language, let code):
            if MermaidRenderer.isMermaidLanguage(language) {
                MermaidDiagramView(code: code)
            } else {
                CodeBlockView(language: language, code: code, copiedBlock: $copiedBlock, blockID: block.id, allowTextSelection: allowTextSelection)
            }

        case .table(let headers, let rows):
            TableBlock(headers: headers, rows: rows, fontSize: max(11.5, bodySize - 3))

        case .math(let formula):
            MathBlock(formula: formula, blockID: block.id, fontSize: max(16, bodySize * 1.12), copiedBlock: $copiedBlock, allowTextSelection: allowTextSelection)

        case .image(let alt, let source):
            ImageBlock(alt: alt, source: source, vaultURL: vaultURL)

        case .embed(let target, let anchor, let alias):
            let preview = previewProvider?(target, anchor)
            let displayName = alias.isEmpty ? (anchor.map { "\(target)#\($0)" } ?? target) : alias
            let fullTarget = anchor.map { "\(target)#\($0)" } ?? target
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.brand)
                    Text(displayName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.brandInk)
                    Spacer()
                    Button("打开源笔记 ↗") {
                        onOpenTarget(fullTarget)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.brand)
                }
                if let preview, preview.exists {
                    Text(preview.snippet.isEmpty ? "（源笔记暂无正文）" : preview.snippet)
                        .font(.system(size: max(13, bodySize - 1.5)))
                        .foregroundStyle(palette.textPrimary)
                        .lineSpacing(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text("未找到嵌入笔记「\(target)」")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.textSecondary)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.softSurface))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(palette.brand.opacity(0.28), lineWidth: 1))

        case .footnoteDef(let id, let content):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("[^\(id)]")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(palette.brandInk)
                MarkdownInlineText(inlines: content, size: max(12.5, bodySize - 2), color: palette.textSecondary, lineSpacing: 4, allowTextSelection: allowTextSelection)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.softSurface.opacity(0.75)))

        case .divider:
            Rectangle()
                .fill(palette.divider)
                .frame(height: 1)
                .padding(.vertical, 8)
        }
    }
}

private struct ListRow: View {
    @Environment(\.lexiPalette) private var palette
    let item: MDListItem
    let fontSize: CGFloat
    let onToggle: (Int) -> Void
    var allowTextSelection: Bool = true

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            marker
            MarkdownInlineText(inlines: item.content, size: fontSize,
                               color: completed ? palette.textSecondary : palette.textPrimary,
                               lineSpacing: fontSize * 0.4, struck: completed,
                               allowTextSelection: allowTextSelection)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, CGFloat(item.depth) * 20)
    }

    private var completed: Bool {
        if case .todo(let checked, _) = item.marker, checked { return true }
        return false
    }

    @ViewBuilder private var marker: some View {
        switch item.marker {
        case .bullet:
            Text("•")
                .font(.system(size: fontSize * 0.95, weight: .semibold))
                .foregroundStyle(palette.brand)
                .frame(width: 14, alignment: .center)
        case .ordered(let number):
            Text("\(number).")
                .font(.system(size: fontSize * 0.92, weight: .medium))
                .foregroundStyle(palette.brand)
                .frame(minWidth: 18, alignment: .trailing)
        case .todo(let checked, let line):
            Button {
                onToggle(line)
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(checked ? palette.brand : Color.clear)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .stroke(checked ? palette.brand : palette.textSecondary.opacity(0.55), lineWidth: 1.2)
                        )
                        .frame(width: 15, height: 15)
                    if checked {
                        Image(systemName: "checkmark")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(palette.inverseText)
                    }
                }
            }
            .buttonStyle(.plain)
            .frame(width: 16, height: 18)
        }
    }
}

private struct CalloutView: View {
    @Environment(\.lexiPalette) private var palette
    let callout: Callout
    let blocks: [MDBlock]
    let fontSize: CGFloat
    var allowTextSelection: Bool = true

    private var tint: Color {
        switch callout.kind {
        case .tip: return palette.success
        case .warning, .caution: return palette.warning
        case .important: return palette.brand
        case .question: return palette.brandInk
        case .quote: return palette.textSecondary
        default: return palette.brand
        }
    }

    private var label: String {
        switch callout.kind {
        case .note: return "NOTE"
        case .tip: return "TIP"
        case .warning: return "WARNING"
        case .important: return "IMPORTANT"
        case .caution: return "CAUTION"
        case .question: return "QUESTION"
        case .quote: return "QUOTE"
        case .example: return "EXAMPLE"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Text("✦")
                    .font(.system(size: 10, weight: .bold))
                Text(label)
                    .font(.system(size: 10.5, weight: .bold))
                    .tracking(0.7)
            }
            .foregroundStyle(tint)

            if !callout.title.isEmpty && callout.title != callout.kind.label {
                Text(callout.title)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(palette.textPrimary)
                    .padding(.top, 1)
            }

            VStack(alignment: .leading, spacing: 7) {
                ForEach(blocks) { block in
                    switch block.kind {
                    case .paragraph(let content):
                        MarkdownInlineText(inlines: content, size: max(13, fontSize - 2),
                                           color: palette.textPrimary, lineSpacing: 4.5,
                                           allowTextSelection: allowTextSelection)
                    case .list(let items):
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(items) { item in
                                HStack(alignment: .firstTextBaseline, spacing: 7) {
                                    Text("•").foregroundStyle(tint)
                                    MarkdownInlineText(inlines: item.content, size: max(13, fontSize - 2),
                                                       color: palette.textPrimary, lineSpacing: 3,
                                                       allowTextSelection: allowTextSelection)
                                }
                            }
                        }
                    default:
                        EmptyView()
                    }
                }
            }
        }
        .padding(.horizontal, LexiTokens.space5)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: LexiTokens.radiusMD, style: .continuous)
                .fill(callout.kind == .note || callout.kind == .important
                      ? palette.calloutBackground
                      : tint.opacity(palette.isDark ? 0.14 : 0.085))
                .overlay(
                    RoundedRectangle(cornerRadius: LexiTokens.radiusMD, style: .continuous)
                        .stroke(callout.kind == .note || callout.kind == .important
                                ? palette.calloutBorder
                                : tint.opacity(palette.isDark ? 0.28 : 0.18), lineWidth: 1)
                )
        )
    }
}

private struct CodeBlockView: View {
    @Environment(\.lexiPalette) private var palette
    let language: String
    let code: String
    @Binding var copiedBlock: String?
    let blockID: String
    var allowTextSelection: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(language.isEmpty ? "TEXT" : language.uppercased())
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .tracking(0.6)
                    .foregroundStyle(palette.textSecondary)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    copiedBlock = blockID
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                        if copiedBlock == blockID { copiedBlock = nil }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: copiedBlock == blockID ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 9.5, weight: .medium))
                        Text(copiedBlock == blockID ? "已复制" : "复制代码")
                            .font(.system(size: 10.5))
                    }
                    .foregroundStyle(palette.textSecondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .frame(height: 30)
            .background(palette.softSurface.opacity(palette.isDark ? 0.4 : 0.55))

            ScrollView(.horizontal, showsIndicators: false) {
                Text(CodeHighlighter.highlight(code, language: language, palette: palette))
                    .lineSpacing(3)
                    .lexiSelectableText(allowTextSelection)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: LexiTokens.radiusMD, style: .continuous)
                .fill(palette.softSurface.opacity(palette.isDark ? 0.5 : 0.62))
                .overlay(
                    RoundedRectangle(cornerRadius: LexiTokens.radiusMD, style: .continuous)
                        .stroke(palette.workspaceLine.opacity(0.7), lineWidth: 0.5)
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: LexiTokens.radiusMD, style: .continuous))
    }
}

private struct TableBlock: View {
    @Environment(\.lexiPalette) private var palette
    let headers: [String]
    let rows: [[String]]
    let fontSize: CGFloat
    private let cellWidth: CGFloat = 156

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(Array(headers.enumerated()), id: \.offset) { _, header in
                        cell(header, isHeader: true)
                    }
                }
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    HStack(spacing: 0) {
                        ForEach(0..<max(headers.count, row.count), id: \.self) { column in
                            cell(column < row.count ? row[column] : "",
                                 isHeader: false,
                                 alternate: index % 2 == 1)
                        }
                    }
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(palette.divider, lineWidth: 0.8)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func cell(_ text: String, isHeader: Bool, alternate: Bool = false) -> some View {
        Text(isHeader ? text : text)
            .font(.system(size: fontSize, weight: isHeader ? .semibold : .regular))
            .foregroundStyle(isHeader ? palette.textPrimary : palette.textSecondary)
            .lineSpacing(3)
            .frame(width: cellWidth, alignment: .leading)
            .frame(minHeight: 44, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                isHeader ? palette.brandSoft.opacity(palette.isDark ? 0.5 : 0.9)
                    : (alternate ? palette.softSurface.opacity(palette.isDark ? 0.2 : 0.28) : palette.surface)
            )
            .overlay(
                Rectangle().fill(palette.divider).frame(height: 0.6),
                alignment: .bottom
            )
    }
}

struct MathBlock: View {
    @Environment(\.lexiPalette) private var palette
    @ObservedObject private var mathService = LexiMathService.shared
    let formula: String
    let blockID: String
    var fontSize: CGFloat = 18
    @Binding var copiedBlock: String?
    var allowTextSelection: Bool = true

    var body: some View {
        let _ = mathService.revision
        let status = mathService.lookup(
            latex: formula,
            displayMode: true,
            fontSize: fontSize,
            colorHex: palette.textPrimaryHex
        )

        VStack(spacing: 8) {
            switch status {
            case .ready(let bitmap):
                ViewThatFits(in: .horizontal) {
                    Image(nsImage: bitmap.image)
                        .frame(maxWidth: .infinity, alignment: .center)
                    ScrollView(.horizontal, showsIndicators: false) {
                        Image(nsImage: bitmap.image)
                            .padding(.horizontal, 4)
                    }
                }
            case .pending:
                Text(LatexRenderer.unicode(formula))
                    .font(.system(size: fontSize, weight: .regular, design: .serif))
                    .italic()
                    .foregroundStyle(palette.textSecondary)
                    .lineSpacing(5)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            case .failed(let message):
                VStack(spacing: 6) {
                    Text(formula)
                        .font(.system(size: max(12.5, fontSize - 4), design: .monospaced))
                        .foregroundStyle(palette.textPrimary)
                        .lexiSelectableText(allowTextSelection)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 5) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10))
                        Text("LaTeX 语法提示：\(message)")
                            .font(.system(size: 11))
                            .lineLimit(2)
                    }
                    .foregroundStyle(palette.error)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if copiedBlock == blockID {
                Text("LaTeX 已复制")
                    .font(.system(size: 9.5))
                    .foregroundStyle(palette.textSecondary)
            }
        }
        .padding(.vertical, 16)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: LexiTokens.radiusMD, style: .continuous)
                .fill(palette.calloutBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: LexiTokens.radiusMD, style: .continuous)
                        .stroke(palette.calloutBorder, lineWidth: 0.75)
                )
        )
        .help(formula)
        .contextMenu {
            Button("复制 LaTeX") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(formula, forType: .string)
                copiedBlock = blockID
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    if copiedBlock == blockID { copiedBlock = nil }
                }
            }
        }
    }
}

private struct ImageBlock: View {
    @Environment(\.lexiPalette) private var palette
    let alt: String
    let source: String
    let vaultURL: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            imageContent
            if !alt.isEmpty {
                Text(alt)
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.textSecondary)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(palette.softSurface.opacity(palette.isDark ? 0.45 : 0.6))
        )
    }

    @ViewBuilder private var imageContent: some View {
        if let url = URL(string: source), let scheme = url.scheme, scheme.hasPrefix("http") {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFit().frame(maxHeight: 420).clipShape(RoundedRectangle(cornerRadius: 8))
                case .failure:
                    placeholder
                default:
                    ProgressView().frame(maxWidth: .infinity, minHeight: 80)
                }
            }
        } else if let resolved = resolveLocalImageURL(), let image = NSImage(contentsOf: resolved) {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxHeight: 420)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        } else {
            placeholder
        }
    }

    private func resolveLocalImageURL() -> URL? {
        guard let vaultURL else { return nil }
        let root = vaultURL.resolvingSymlinksInPath().standardizedFileURL
        let rootPrefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        let clean = source.removingPercentEncoding ?? source
        let direct = vaultURL.appendingPathComponent(clean).resolvingSymlinksInPath().standardizedFileURL
        var isDir: ObjCBool = false
        if direct.path.hasPrefix(rootPrefix),
           FileManager.default.fileExists(atPath: direct.path, isDirectory: &isDir),
           !isDir.boolValue {
            return direct
        }
        let stripped = clean.replacingOccurrences(of: "^(\\.\\./)+", with: "", options: .regularExpression)
        let fromAttachments = vaultURL.appendingPathComponent(stripped).resolvingSymlinksInPath().standardizedFileURL
        isDir = false
        if fromAttachments.path.hasPrefix(rootPrefix),
           FileManager.default.fileExists(atPath: fromAttachments.path, isDirectory: &isDir),
           !isDir.boolValue {
            return fromAttachments
        }
        return nil
    }

    private var placeholder: some View {
        HStack(spacing: 8) {
            Image(systemName: "photo")
                .font(.system(size: 14))
            Text("图片暂时无法显示")
                .font(.system(size: 12))
            Text(source)
                .font(.system(size: 10, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
                .opacity(0.7)
        }
        .foregroundStyle(palette.textSecondary)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}


private struct LiveBlockContainer<Content: View>: View {
    let palette: ThemePalette
    let onEdit: (() -> Void)?
    @ViewBuilder let content: () -> Content
    @State private var hovering = false

    var body: some View {
        content()
            .overlay(alignment: .topTrailing) {
                if let onEdit, hovering {
                    Button(action: onEdit) {
                        HStack(spacing: 3) {
                            Image(systemName: "pencil")
                                .font(.system(size: 8.5, weight: .semibold))
                            Text("编辑")
                                .font(.system(size: 9.5, weight: .medium))
                        }
                        .foregroundStyle(palette.brandInk)
                        .padding(.horizontal, 6)
                        .frame(height: 20)
                        .background(Capsule().fill(palette.workspacePage.opacity(0.94)))
                        .overlay(Capsule().stroke(palette.workspaceLine, lineWidth: 0.6))
                    }
                    .buttonStyle(.plain)
                    .help("编辑此段源码")
                    .padding(.top, -2)
                    .transition(.opacity)
                }
            }
            .onHover { hovering = $0 }
    }
}
