// Shows the AI's Markdown answers: headings, bold, italics, lists, quotes,
// code and tables. The `markdown` package parses; this file turns the result
// into widgets. Parsing is a little stricter than standard Markdown so that
// math written as plain text survives (see [parseMarkdown]).

import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';

import 'app_theme.dart' show terminalFont;
import 'latex.dart';
import 'math_view.dart';

/// Parses [text]. Differences from standard Markdown, all to protect math:
/// the * in 2*x*y is a times sign, a line starting with "+ " is a sum and
/// not a bullet, indented lines aren't code, "---" under a line is a rule
/// and not a heading, and x<y is never HTML. Formulas in LaTeX
/// become [MathNode]s.
List<md.Node> parseMarkdown(String text) {
  // Formulas are taken out first, leaving a numbered mark, so that Markdown
  // can't read their * _ | and line breaks as its own.
  final formulas = <LatexMath>[];
  final marked = replaceLatex(
    text.replaceAll('\r\n', '\n').replaceAll(RegExp('[\uE000\uE001]'), ''),
    (math) {
      formulas.add(math);
      return '\uE000${formulas.length - 1}\uE001';
    },
  );
  var inCode = false;
  final lines = [
    for (final line in marked.split('\n'))
      () {
        if (line.trimLeft().startsWith('```')) inCode = !inCode;
        return inCode
            ? line
            : line.replaceFirst(RegExp(r'^\s*\+(?=\s)'), r'\+');
      }(),
  ];
  return md.Document(
    extensionSet: md.ExtensionSet.none,
    encodeHtml: false,
    withDefaultBlockSyntaxes: false,
    blockSyntaxes: const [
      md.EmptyBlockSyntax(),
      md.FencedCodeBlockSyntax(),
      md.HeaderSyntax(),
      md.TableSyntax(),
      md.BlockquoteSyntax(),
      md.HorizontalRuleSyntax(),
      md.UnorderedListSyntax(),
      md.OrderedListSyntax(),
      md.ParagraphSyntax(),
    ],
    inlineSyntaxes: [_TimesSign(), _Formula(formulas)],
  ).parseLines(lines);
}

/// A formula; as text, its plain Unicode form.
class MathNode extends md.Element {
  MathNode(this.math) : super.text('math', math.plain);

  final LatexMath math;
}

class _Formula extends md.InlineSyntax {
  _Formula(this.formulas) : super('\uE000(\\d+)\uE001');

  final List<LatexMath> formulas;

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(MathNode(formulas[int.parse(match[1]!)]));
    return true;
  }
}

/// Keeps a single * between two terms, as in 2*x*y, as it is.
class _TimesSign extends md.InlineSyntax {
  _TimesSign() : super(r'\*', startCharacter: 0x2A);

  static final _before = RegExp(r'''[^\s*(\[{"'.,:;!?\-–—/+=]''');
  static final _after = RegExp(r'''[^\s*)\]}"'.,:;!?\-–—/+=]''');

  @override
  bool tryMatch(md.InlineParser parser, [int? startMatchPos]) {
    final s = parser.source;
    final i = startMatchPos ?? parser.pos;
    if (i == 0 || i + 1 >= s.length) return false;
    if (!_before.hasMatch(s[i - 1]) || !_after.hasMatch(s[i + 1])) return false;
    return super.tryMatch(parser, startMatchPos);
  }

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(md.Text('*'));
    return true;
  }
}

/// [text] as formatted, selectable Markdown.
class MarkdownText extends StatefulWidget {
  const MarkdownText(this.text, {super.key, this.style});

  final String text;

  /// For ordinary text; the rest is derived from it.
  final TextStyle? style;

  @override
  State<MarkdownText> createState() => _MarkdownTextState();
}

class _MarkdownTextState extends State<MarkdownText> {
  late List<md.Node> _nodes = parseMarkdown(widget.text);

  @override
  void didUpdateWidget(MarkdownText old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) _nodes = parseMarkdown(widget.text);
  }

  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(context).style.merge(widget.style);
    return SelectionArea(
      child: _Blocks(nodes: _nodes, style: style),
    );
  }
}

const _blockTags = {
  'p', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', //
  'ul', 'ol', 'pre', 'blockquote', 'table', 'hr',
};

/// Blocks under each other. Loose inline nodes (a list item's text) are
/// gathered into paragraphs.
class _Blocks extends StatelessWidget {
  const _Blocks({required this.nodes, required this.style, this.gap = 8});

  final List<md.Node> nodes;
  final TextStyle style;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final blocks = <Widget>[];
    var inline = <md.Node>[];
    void flush() {
      if (inline.isEmpty) return;
      blocks.add(Text.rich(_spans(context, inline, style)));
      inline = [];
    }

    for (final node in nodes) {
      if (node is md.Element && _blockTags.contains(node.tag)) {
        flush();
        blocks.add(_block(context, node));
      } else {
        inline.add(node);
      }
    }
    flush();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, block) in blocks.indexed)
          i == 0
              ? block
              : Padding(
                  padding: EdgeInsets.only(top: gap),
                  child: block,
                ),
      ],
    );
  }

  Widget _block(BuildContext context, md.Element e) {
    final scheme = Theme.of(context).colorScheme;
    final children = e.children ?? const <md.Node>[];
    switch (e.tag) {
      case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
        final scale = switch (e.tag) {
          'h1' => 1.3,
          'h2' => 1.2,
          'h3' => 1.1,
          _ => 1.0,
        };
        return Text.rich(
          _spans(
            context,
            children,
            style.copyWith(
              fontSize: (style.fontSize ?? 16) * scale,
              fontWeight: FontWeight.bold,
            ),
          ),
        );
      case 'ul' || 'ol':
        return _list(e, children);
      case 'pre':
        return Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: scheme.surface,
            borderRadius: BorderRadius.circular(6),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Text(
              e.textContent.trimRight(),
              softWrap: false,
              style: _code(style),
            ),
          ),
        );
      case 'blockquote':
        return Container(
          padding: const EdgeInsets.only(left: 10),
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: scheme.outline, width: 3)),
          ),
          child: _Blocks(nodes: children, style: style),
        );
      case 'table':
        return _table(context, e, scheme);
      case 'hr':
        return Divider(height: 8, color: scheme.outline);
      default:
        return Text.rich(_spans(context, children, style));
    }
  }

  Widget _list(md.Element e, List<md.Node> items) {
    final ordered = e.tag == 'ol';
    var number = int.tryParse(e.attributes['start'] ?? '') ?? 1;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, item) in items.whereType<md.Element>().indexed)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 20),
                  child: Text(ordered ? '${number++}. ' : '•', style: style),
                ),
                Flexible(
                  child: _Blocks(
                    nodes: item.children ?? const [],
                    style: style,
                    gap: 4,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _table(BuildContext context, md.Element table, ColorScheme scheme) {
    final rows = [
      for (final section in table.children!.whereType<md.Element>())
        ...section.children!.whereType<md.Element>(),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Table(
        defaultColumnWidth: const IntrinsicColumnWidth(),
        border: TableBorder.all(color: scheme.outline),
        children: [
          for (final row in rows)
            TableRow(
              children: [
                for (final cell in row.children!.whereType<md.Element>())
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    child: Text.rich(
                      _spans(
                        context,
                        cell.children ?? const [],
                        cell.tag == 'th'
                            ? style.copyWith(fontWeight: FontWeight.bold)
                            : style,
                      ),
                      textAlign: switch (cell.attributes['align']) {
                        'center' => TextAlign.center,
                        'right' => TextAlign.right,
                        _ => TextAlign.left,
                      },
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

TextStyle _code(TextStyle style) => style.copyWith(
  fontFamily: terminalFont,
  fontSize: (style.fontSize ?? 16) * 0.92,
);

TextSpan _spans(BuildContext context, List<md.Node> nodes, TextStyle style) {
  final scheme = Theme.of(context).colorScheme;
  InlineSpan span(md.Node node) {
    if (node is MathNode) return mathSpan(node.math, style);
    if (node is! md.Element) {
      return TextSpan(text: node.textContent, style: style);
    }
    final children = node.children ?? const <md.Node>[];
    return switch (node.tag) {
      'br' => TextSpan(text: '\n', style: style),
      'strong' => _spans(
        context,
        children,
        style.copyWith(fontWeight: FontWeight.bold),
      ),
      'em' => _spans(
        context,
        children,
        style.copyWith(fontStyle: FontStyle.italic),
      ),
      'code' => TextSpan(
        text: node.textContent,
        style: _code(style).copyWith(backgroundColor: scheme.surface),
      ),
      // Links aren't opened from here, so show where they go.
      'a' => TextSpan(
        text: node.textContent == node.attributes['href']
            ? node.textContent
            : '${node.textContent} (${node.attributes['href']})',
        style: style,
      ),
      'img' => TextSpan(text: node.attributes['alt'] ?? '', style: style),
      _ => _spans(context, children, style),
    };
  }

  return TextSpan(children: [for (final node in nodes) span(node)]);
}
