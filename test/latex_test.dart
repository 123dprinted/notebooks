import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notebooks/latex.dart';
import 'package:notebooks/markdown_text.dart';

/// The text as it appears in the chat.
String shown(String text) =>
    parseMarkdown(text).map((n) => n.textContent).join('\n');

void main() {
  Future<void> show(WidgetTester tester, String text) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 280,
          child: SingleChildScrollView(child: MarkdownText(text)),
        ),
      ),
    ),
  );

  testWidgets('formulas are typeset wherever they stand', (tester) async {
    for (final text in [
      r'so $\frac{1}{2}x$ and **$\sqrt{x}$**, \frac{a}{b}',
      '## The \$x^2\$ rule\n\n- \$a_1\$\n- b\n\n> \$\\pi\$',
      '| \$x\$ | y |\n|---|---|\n| \$\\frac{1}{2}\$ | 50\$\\%\$ |',
      r'$$x = \frac{-b \pm \sqrt{b^2 - 4ac}}{2a}$$',
      r'$$\begin{align*} 2x &= 6 \\ x &= 3 \end{align*}$$',
      r'$$x &= 1 \\ y &= 2 \tag{1}$$',
      r'$$A = \begin{pmatrix} 1 & 2 & 3 & 4 & 5 & 6 & 7 & 8 & 9 & 10 & 11 '
          r'& 12 & 13 & 14 \end{pmatrix}$$',
      r'$50%$',
    ]) {
      await show(tester, text);
      expect(tester.takeException(), isNull, reason: text);
      expect(find.byType(Math), findsWidgets, reason: text);
      final math = tester.widgetList<Math>(find.byType(Math));
      expect(math.every((m) => m.parseError == null), isTrue, reason: text);
      for (final box in find.byType(Math).evaluate()) {
        expect(box.size!.isEmpty, isFalse, reason: text);
      }
    }
  });

  testWidgets('what cannot be typeset shows as Unicode math', (tester) async {
    await show(tester, r'so $\foo + \frac{x^2}{3}$ ok');
    expect(tester.takeException(), isNull);
    expect(find.byType(Math), findsNothing);
    expect(find.text(r'so \foo + x²/3 ok', findRichText: true), findsOneWidget);
  });

  void check(Map<String, String> cases) {
    cases.forEach((from, to) => expect(shown(from), to, reason: from));
  }

  test('long formulas break only between terms', () {
    expect(splitLatex(r'x = -y + 2'), ['x ={}', ' -y +{}', ' 2']);
    expect(splitLatex(r'\int (-a+b) \, dx'), [r'\int (-a+b) \, dx']);
    expect(splitLatex(r'e^{a+b} - \left[0, 1\right) + e^-'), [
      r'e^{a+b} -{}',
      r' \left[0, 1\right) +{}',
      ' e^-',
    ]);
    expect(splitLatex(r'\begin{aligned}x&=1\end{aligned}'), hasLength(1));
    expect(splitLatex('[0, 1) = a + b'), hasLength(3));
    expect(splitLatex('(a = b'), ['(a = b']);
  });

  test('powers, indices and symbols', () {
    check({
      r'$x^2$': 'x²',
      r'$x^{n+1}$': 'xⁿ⁺¹',
      r'$e^{-x}$': 'e⁻ˣ',
      r'$x^{1/2}$': 'x^(1/2)',
      r'$x_1 + x_{12}$': 'x₁ + x₁₂',
      r'$a_B$': 'a_B',
      r'$90^\circ$': '90°',
      r"$f'(x) \leq 2\pi r$": 'f′(x) ≤ 2π r',
      r'$3 \cdot 4 \neq 3\times5$': '3 · 4 ≠ 3×5',
      r'$x \in \mathbb{R}$': 'x ∈ ℝ',
      r'$50\%$': '50%',
    });
  });

  test('fractions keep their meaning on one line', () {
    check({
      r'$\frac{1}{2}$': '1/2',
      r'$\frac{dy}{dx}$': 'dy/dx',
      r'$\frac{x^2}{3} + C$': 'x²/3 + C',
      r'$\frac{x+1}{x-1}$': '(x+1)/(x−1)',
      r'$\frac{1}{2x}$': '1/(2x)',
      r'$\frac{x^n}{n!}$': 'xⁿ/n!',
      r'$\frac{1}{2}x$': '(1/2)x',
      r'$2\frac{1}{2}$': '2(1/2)',
      r'$\frac12 \sin x$': '(1/2) sin x',
      r'$\frac{\frac{a}{b}}{c}$': '(a/b)/c',
      r'$\frac{x^{n+1}}{n+1}$': 'xⁿ⁺¹/(n+1)',
      r'$\sqrt{2} + \sqrt{x+1} + \sqrt[3]{8}$': '√2 + √(x+1) + ∛8',
    });
  });

  test('functions, integrals, sums and limits', () {
    check({
      r'$\sin(x)$': 'sin(x)',
      r'$x\sin x$': 'x sin x',
      r'$\sin^2\theta$': 'sin² θ',
      r'$-\int v du$': '−∫ v du',
      r'$\int_0^1 x^2 \, dx$': '∫₀¹ x² dx',
      r'$\int_0^{\pi}\cos x\,dx$': '∫₀^π cos x dx',
      r'$\sum_{i=1}^{n} i$': '∑ᵢ₌₁ⁿ i',
      r'$\lim_{x \to 0} \frac{\sin x}{x}$': 'lim_(x→0) (sin x)/x',
      r'$\left(\frac{a}{b}\right)^2$': '(a/b)²',
      r'$\left. x^2 \right|_0^1$': 'x² |₀¹',
      r'$2 \text{ if well-known}$': '2 if well-known',
      r'$\foo{x}$': r'\foox',
    });
  });

  test('every way to mark math works', () {
    check({
      r'\(x^2\) and \[ y^2 \]': 'x² and y²',
      'So:\n\$\$\nx^2 = 4\n\$\$\nand': 'So:\nx² = 4\nand',
      r'the \frac{1}{2} and 2\pi here': 'the 1/2 and 2π here',
      r'so \frac{1}{2}x and x\sin\theta, **\pi**': 'so (1/2)x and x sin θ, π',
      r'**$\sin(x)$** term': 'sin(x) term',
      r'$a*b*c$ and $|x|$ < 3': 'a*b*c and |x| < 3',
    });
    expect(
      shown('\$\$\\begin{aligned} 2x &= 6 \\\\ x &= 3 \\end{aligned}\$\$'),
      '2x = 6\nx = 3',
    );
    const v = r'\begin{pmatrix} x \\ y \end{pmatrix}';
    const m = r'\begin{pmatrix} 2 & 1 \\ 1 & -1 \end{pmatrix}';
    expect(shown('\$A = $m $v\$'), 'A = [2, 1; 1, −1] [x; y]');
    expect(
      shown('\$\$\\begin{aligned} $v &= $m \\\\ x &= 1 \\end{aligned}\$\$'),
      '[x; y] = [2, 1; 1, −1]\nx = 1',
    );
    expect(
      shown(r'$|x| = \begin{cases} x & x \ge 0 \\ -x & x < 0 \end{cases}$'),
      '|x| =\nx, x ≥ 0\n−x, x < 0',
    );
    // A sum or difference at the start of a line doesn't become a list.
    expect(shown('\$\$- 2x\$\$'), '− 2x');
    expect(
      parseMarkdown('| a | b |\n|---|---|\n| \$|x|\$ | 2 |').single.textContent,
      'ab|x|2',
    );
  });

  test('prices, code and unfinished LaTeX are left alone', () {
    for (final text in [
      r'It costs $5 and $10.',
      r'$5-$10',
      r'$5 today or maybe 5$',
      r'$HOME and $PATH',
      r'C:\temp\to',
      r'a lone $ sign',
    ]) {
      expect(shown(text), text);
    }
    expect(shown(r'`$x^2$`'), r'$x^2$');
    expect(shown('```\n\$x^2\$ \\pi\n```').trim(), r'$x^2$ \pi');
    for (final broken in [
      r'$\frac{1}{$', r'$\frac$', r'$x^$', r'$\sqrt$', r'$}$', //
      r'$\begin{aligned} x$', r'$\left$', r'\frac', r'\', r'$\$',
    ]) {
      shown(broken);
    }
  });
}
