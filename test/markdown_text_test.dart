import 'package:flutter_test/flutter_test.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';
import 'package:notebooks/markdown_text.dart';

String html(String text) => md.renderToHtml(parseMarkdown(text)).trim();

void main() {
  test('formatting is parsed', () {
    expect(html('**Next step**'), '<p><strong>Next step</strong></p>');
    expect(html('an *inner* function.'), contains('<em>inner</em>'));
    expect(html('(*u* here)'), contains('<em>u</em>'));
    expect(html('## Why'), '<h2>Why</h2>');
    expect(html('1. a\n2. b'), contains('<ol>'));
    expect(html('| a | b |\n|---|---|\n| 1 | 2 |'), contains('<table>'));
  });

  test('plain-text math is left alone', () {
    for (final math in [
      '2*x*y = 6',
      '3*(x+1)*2',
      'x_1 + x_2 = 5',
      'x<y and y>z',
      '<b>x</b>',
      'a = 5 & b = 3',
      '~5 to ~6',
      '√2·π → ∫ x² dx = x³/3 + C',
    ]) {
      expect(html(math), '<p>$math</p>');
    }
    expect(html('y = x²\n+ 2x\n---'), startsWith('<p>y = x²\n+ 2x</p>'));
    expect(html('+ C'), '<p>+ C</p>');
    expect(html('    = 5'), isNot(contains('<code>')));
  });

  testWidgets('an answer shows without its Markdown symbols', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 280,
            child: SingleChildScrollView(
              child: MarkdownText(
                '## Check\n\nYour **first** line is `right`.\n\n'
                '3. Look at the sign\n   - it flips\n4. Redo it\n\n'
                '> Hint\n\n---\n\n```\nu = x² and a very long line of code '
                'that does not fit\n```\n\n'
                '| x | a wide column of text | another wide column |\n'
                '|---|:-:|--:|\n| 1 | 2 | 3 |',
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Check', findRichText: true), findsOneWidget);
    expect(
      find.text('Your first line is right.', findRichText: true),
      findsOneWidget,
    );
    expect(find.text('3. ', findRichText: true), findsOneWidget);
    expect(find.text('4. ', findRichText: true), findsOneWidget);
    expect(find.text('it flips', findRichText: true), findsOneWidget);
    expect(find.byType(Table), findsOneWidget);
    expect(find.textContaining('**', findRichText: true), findsNothing);
  });
}
