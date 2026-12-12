// Finds LaTeX in the AIs' answers. Each formula is kept as LaTeX, for
// math_view.dart to typeset, and also written as plain Unicode math on one
// line ($\frac{x^2}{3}$ → x²/3), which is shown when it can't be typeset.
// On one line a fraction becomes a/b, a matrix becomes [1, 2; 3, 4], and an
// unknown command stays as it was written.

/// One formula in an answer.
class LatexMath {
  LatexMath(String tex, this.plain, {this.display = false})
    : tex = _normalize(tex);

  /// Ready for the typesetter.
  final String tex;

  /// The same as Unicode math, on one line where possible.
  final String plain;

  /// Set apart from the text, so it may be bigger.
  final bool display;

  /// Rewrites what the typesetter doesn't know.
  static String _normalize(String tex) {
    var s = tex
        .trim()
        // A % would start a comment; in an answer it's a percent sign.
        .replaceAllMapped(RegExp(r'(?<!\\)%'), (_) => r'\%')
        .replaceAll(
          RegExp(r'\\(tag|label)\*?\{[^}]*\}|\\(nonumber|notag)\b'),
          '',
        )
        .replaceAll(RegExp(r'\\(begin|end)\{equation\*?\}'), '')
        .replaceAllMapped(
          RegExp(
            r'\\(begin|end)\{(align|gather|gathered|split|eqnarray|multline)\*?\}',
          ),
          (m) => '\\${m[1]}{aligned}',
        )
        .trim();
    if (!s.contains(r'\begin') && s.contains(r'\\')) {
      s = '\\begin{aligned}$s\\end{aligned}';
    }
    return s;
  }
}

/// [text] with every formula replaced by what [replace] returns, ready for
/// the Markdown parser. Code and prices are left alone. Symbols written
/// without dollar signs, like \pi, simply become Unicode.
String replaceLatex(String text, String Function(LatexMath math) replace) {
  if (!text.contains(r'$') && !text.contains(r'\')) return text;
  final out = StringBuffer();
  var i = 0;
  while (i < text.length) {
    final m = _token.matchAsPrefix(text, i) as RegExpMatch?;
    if (m == null) {
      out.write(text[i++]);
      continue;
    }
    String? group(String name) => m.namedGroup(name);
    final inline = group('inline');
    final command = group('command');
    final display = group('display') ?? group('square') ?? group('env');
    final math = display ?? group('round');
    if (math != null || (inline != null && !_price.hasMatch(inline))) {
      final tex = math ?? inline!;
      out.write(
        replace(
          LatexMath(tex, _Latex(tex).convert(), display: display != null),
        ),
      );
      i = m.end;
    } else if (command != null && _Latex.knows(command)) {
      // A command without dollar signs around it.
      final latex = _Latex(text, i);
      final plain = latex.bare(i == 0 ? '' : text[i - 1]);
      final tex = text.substring(i, latex.pos);
      out.write(
        tex.contains('{') ? replace(LatexMath(tex, plain)) : _escape(plain),
      );
      i = latex.pos;
    } else if (inline != null) {
      out.write(text[i++]);
    } else {
      out.write(m[0]);
      i = m.end;
    }
  }
  return out.toString();
}

/// Splits a formula where a line may end: after =, +, − and the like, but
/// not inside brackets, and not after the sign of a negative number. (The
/// typesetter can do this too, but breaks in both of those places.)
List<String> splitLatex(String tex) {
  final pieces = <String>[];
  var start = 0;
  var depth = 0;
  var afterTerm = false;
  for (final m in _part.allMatches(tex)) {
    final part = m[0]!;
    if (part.trim().isEmpty) continue;
    if (part.startsWith(r'\left') && m[1] != null || part == r'\begin') {
      depth++;
      afterTerm = false;
    } else if (part.startsWith(r'\right') && m[1] != null || part == r'\end') {
      depth--;
      afterTerm = true;
    } else if ('{[('.contains(part)) {
      depth++;
      afterTerm = false;
    } else if (')]}'.contains(part)) {
      depth--;
      afterTerm = true;
    } else if (_relations.contains(part) ||
        (afterTerm && const {'+', '-', r'\pm', r'\mp'}.contains(part))) {
      if (depth == 0) {
        // The empty group keeps the space after the sign.
        pieces.add('${tex.substring(start, m.end)}{}');
        start = m.end;
      }
      afterTerm = false;
    } else {
      afterTerm = !'+-^_,&'.contains(part);
    }
    if (depth < 0) return [tex];
  }
  if (depth != 0) return [tex]; // unmatched brackets
  final rest = tex.substring(start);
  if (rest.trim().isEmpty) return [tex];
  return [...pieces, rest];
}

final _part = RegExp(
  r'\\(?:left|right)(?![a-zA-Z])\s*(\\[a-zA-Z]+|\\.|.)|\\[a-zA-Z]+|\\.|\s+|.',
  dotAll: true,
);

const _relations = {
  '=', '<', '>', r'\le', r'\leq', r'\ge', r'\geq', r'\ne', r'\neq', //
  r'\approx', r'\equiv', r'\to', r'\rightarrow', r'\Rightarrow', r'\implies',
  r'\iff', r'\Leftrightarrow',
};

final _token = RegExp(
  // Code, and a \$ that is meant as a dollar sign: both stay.
  r'```[\s\S]*?(?:```|$)'
  r'|(?<tick>`+)[^`][\s\S]*?(?<!`)\k<tick>(?!`)'
  r'|\\\$'
  r'|\$\$(?<display>[\s\S]+?)\$\$'
  r'|\\\[(?<square>[\s\S]+?)\\\]'
  r'|\\\((?<round>[\s\S]+?)\\\)'
  r'|(?<env>\\begin\{(?<name>[a-z]+\*?)\}[\s\S]*?\\end\{\k<name>\})'
  // As in Pandoc: no space just inside the signs, no digit right after.
  r'|\$(?<inline>(?![\s$])(?:\\.|[^$\\\n])*?(?<!\s))\$(?!\d)'
  r'|(?<!\\|\b[A-Za-z]:\\\S*)\\(?<command>[a-zA-Z]+)',
);

/// "$5 today or 5$": starts with an amount and goes on in words.
final _price = RegExp(r'^\d[^\\]*[\s(][a-zA-Z]{3,}');

String _escape(String text) =>
    text.replaceAllMapped(RegExp(r'[\\`*_\[\]<>|#~+]'), (m) => '\\${m[0]}');

class _Latex {
  _Latex(this.s, [this.pos = 0]);

  final String s;
  int pos;

  /// How many \begin…\end pairs [pos] is inside.
  int _environments = 0;

  static bool knows(String command) =>
      _symbols.containsKey(command) ||
      _functions.contains(command) ||
      _styles.contains(command) ||
      _accents.containsKey(command) ||
      const {
        'frac', 'dfrac', 'tfrac', 'sqrt', 'binom', 'left', 'right', //
        'text', 'textbf', 'textit', 'textrm', 'mathbb',
      }.contains(command);

  String convert() {
    final lines = _sequence().split('\n');
    return [
      for (final line in lines)
        if (line.trim().isNotEmpty) line.trim(),
    ].join('\n');
  }

  /// A command in ordinary text, with what is attached to it: it ends at the
  /// first space, sign or punctuation mark. [before] is the character in
  /// front of it.
  String bare(String before) =>
      _sequence(before: before, bare: true).substring(before.length);

  static final _attached = RegExp(r'[a-zA-Z0-9^_{]|\\[a-zA-Z]');

  bool get _done => pos >= s.length;
  String get _next => _done ? '' : s[pos];

  static final _termEnd = RegExp(r'[\p{L}\p{N})\]!′]$', unicode: true);
  static final _wordEnd = RegExp(r'[\p{L}\p{N})\]]$', unicode: true);

  /// Everything up to [end] (which is read too), or to the end.
  String _sequence({
    String? end,
    String before = '',
    bool bare = false,
    bool cell = false,
  }) {
    var out = before;
    while (!_done) {
      if (bare && _attached.matchAsPrefix(s, pos) == null) break;
      if (end != null && _next == end) {
        pos++;
        break;
      }
      final command = _peekCommand();
      if (command == 'end' && _environments > 0) break;
      if (cell && (_next == '&' || s.startsWith(r'\\', pos))) break;
      if (_isFraction(command)) {
        pos += command!.length + 1;
        final fraction = _fraction();
        // 2½x has to stay readable: 2(1/2)x, not 21/2x.
        final wrap =
            fraction.contains('/') &&
            (_termEnd.hasMatch(out) || _factorFollows(bare: bare));
        out += wrap ? '($fraction)' : fraction;
        continue;
      }
      if (_functions.contains(command)) {
        if (_wordEnd.hasMatch(out)) out += ' ';
        pos += command!.length + 1;
        out += (_functionNames[command] ?? command) + scripts();
        if (!_done && !RegExp(r'[\s(\[)}\]|,.;&]').hasMatch(_next)) {
          final after = _peekCommand();
          if (after != 'left' && after != 'right') out += ' ';
        }
        continue;
      }
      if (_next == '^' || _next == '_') {
        out += scripts();
        // ∫₀¹x → ∫₀¹ x
        if (_bigOperator.hasMatch(out) && !_done && _next.trim().isNotEmpty) {
          out += ' ';
        }
        continue;
      }
      final piece = atom();
      out += out.isEmpty || out.endsWith(' ')
          ? piece.replaceFirst(RegExp('^ +'), '')
          : piece;
    }
    return out;
  }

  static final _bigOperator = RegExp(r'[∫∬∭∮∑∏][^\s∫∬∭∮∑∏]*$');

  static bool _isFraction(String? command) =>
      command == 'frac' || command == 'dfrac' || command == 'tfrac';

  String? _peekCommand() =>
      RegExp(r'\\([a-zA-Z]+)').matchAsPrefix(s, pos)?.group(1);

  bool _factorFollows({bool bare = false}) {
    if (bare && _next.trim().isEmpty) return false;
    final rest = s.substring(pos).trimLeft();
    if (RegExp(r'[\p{L}\p{N}(^]', unicode: true).matchAsPrefix(rest) != null) {
      // "dx" after a fraction reads fine as it is when there is a space.
      return !(_next == ' ' && rest.startsWith(RegExp(r'd[a-z]\b')));
    }
    final command = RegExp(r'\\([a-zA-Z]+)').matchAsPrefix(rest)?.group(1);
    return command != null &&
        (_functions.contains(command) ||
            _isFraction(command) ||
            command == 'sqrt' ||
            command == 'left' ||
            RegExp(
              r'^\p{L}$',
              unicode: true,
            ).hasMatch(_symbols[command] ?? ''));
  }

  /// One character, group or command, without any ^ or _ after it.
  String atom() {
    final c = s[pos++];
    switch (c) {
      case '{':
        return _sequence(end: '}');
      case '}' || '&':
        return '';
      case '-':
        return '−';
      case "'":
        return '′';
      case '~':
        return ' ';
      case r'\':
        return _command();
    }
    if (c.trim().isEmpty) {
      while (!_done && _next.trim().isEmpty) {
        pos++;
      }
      return ' ';
    }
    // Keep both halves of a character outside the basic plane together.
    if ((c.codeUnitAt(0) & 0xFC00) == 0xD800 && !_done) return c + s[pos++];
    return c;
  }

  String _argument() {
    while (!_done && _next.trim().isEmpty) {
      pos++;
    }
    if (_done || _next == '}') return '';
    if (_isFraction(_peekCommand())) {
      pos += _peekCommand()!.length + 1;
      return _fraction();
    }
    return atom().trim();
  }

  /// The argument as typed, for \text{…}.
  String _rawArgument() {
    final start = RegExp(r'\s*\{').matchAsPrefix(s, pos);
    if (start == null) return _argument();
    pos = start.end;
    final from = pos;
    var depth = 1;
    while (!_done) {
      final c = s[pos++];
      if (c == r'\' && !_done) {
        pos++;
      } else if (c == '{') {
        depth++;
      } else if (c == '}' && --depth == 0) {
        return _unescape(s.substring(from, pos - 1));
      }
    }
    return _unescape(s.substring(from));
  }

  static String _unescape(String text) =>
      text.replaceAllMapped(RegExp(r'\\([%$&#_{}])'), (m) => m[1]!);

  String _command() {
    if (_done) return r'\';
    final name = RegExp('[a-zA-Z]+').matchAsPrefix(s, pos)?.group(0);
    if (name == null) {
      final c = s[pos++];
      switch (c) {
        case r'\':
          pos = RegExp(r'\s*(\[[^\]]*\])?').matchAsPrefix(s, pos)!.end;
          return '\n';
        case ',' || ';' || ':' || '>' || ' ' || '\n':
          return ' ';
        case '!':
          return '';
        case '|':
          return '‖';
        case '(' || ')' || '[' || ']':
          return '';
      }
      return c;
    }
    pos += name.length;
    if (_symbols[name] case final symbol?) return symbol;
    if (_functions.contains(name)) return _functionNames[name] ?? name;
    if (_accents[name] case final accent?) {
      final arg = _argument();
      return arg.length == 1 ? '$arg$accent' : arg;
    }
    switch (name) {
      case 'frac' || 'dfrac' || 'tfrac':
        return _fraction();
      case 'sqrt':
        return _root();
      case 'binom' || 'dbinom' || 'tbinom':
        return 'C(${_argument()}, ${_argument()})';
      case 'text' || 'textbf' || 'textit' || 'textrm' || 'mbox':
        return _rawArgument();
      case 'mathbb':
        final arg = _argument();
        return _blackboard[arg] ?? arg;
      case 'left' || 'right' || 'middle':
        // "\left." is an invisible bracket.
        pos = RegExp(r'\s*\.?').matchAsPrefix(s, pos)!.end;
        return '';
      case 'begin':
        return _environment();
      case 'end':
        _rawArgument();
        return '';
    }
    if (_styles.contains(name)) return '';
    return '\\$name';
  }

  String _fraction() {
    final top = _argument();
    final bottom = _argument();
    if (bottom.isEmpty) return top;
    final simpleTop =
        _isWrapped(top) || !RegExp(r'[\s+−±∓=/<>≤≥]').hasMatch(top);
    final simpleBottom = _isWrapped(bottom) || _single.hasMatch(bottom);
    return '${simpleTop ? top : '($top)'}/'
        '${simpleBottom ? bottom : '($bottom)'}';
  }

  String _root() {
    var sign = '√';
    final index = RegExp(r'\s*\[([^\]]*)\]').matchAsPrefix(s, pos);
    if (index != null) {
      pos = index.end;
      final n = _Latex(index[1]!).convert();
      sign = switch (n) {
        '2' => '√',
        '3' => '∛',
        '4' => '∜',
        _ => '${_raise(n, _superscripts) ?? '$n-th '}√',
      };
    }
    final arg = _argument();
    final plain = RegExp(r'^(\d+(\.\d+)?|\p{L})$', unicode: true);
    return plain.hasMatch(arg) || _isWrapped(arg) ? '$sign$arg' : '$sign($arg)';
  }

  /// A number, or one letter with its powers (dx counts as one).
  static final _single = RegExp(
    r"^(\d+(\.\d+)?!?|[d∂]?\p{L}[′⁰¹²³⁴-ⁿ₀-ₜᵃ-ᶻ]*!?|∞)$",
    unicode: true,
  );

  static bool _isWrapped(String text) {
    if (!text.startsWith('(') || !text.endsWith(')')) return false;
    var depth = 0;
    for (var i = 0; i < text.length; i++) {
      if (text[i] == '(') depth++;
      if (text[i] == ')' && --depth == 0) return i == text.length - 1;
    }
    return false;
  }

  /// Any powers and indices at [pos].
  String scripts() {
    var out = '';
    while (_next == '^' || _next == '_') {
      final up = s[pos++] == '^';
      final arg = _argument();
      if (arg.isEmpty) continue;
      if (up && const {'°', '′', '″'}.contains(arg)) {
        out += arg;
        continue;
      }
      final small = _raise(arg, up ? _superscripts : _subscripts);
      if (small != null) {
        out += small;
      } else {
        final sign = up ? '^' : '_';
        // "x → 0" under a limit is easier to read close together.
        final tight = arg.replaceAll(' ', '');
        final single = tight.length == 1 || _isWrapped(tight);
        out += single ? '$sign$tight' : '$sign($tight)';
      }
    }
    return out;
  }

  static String? _raise(String text, Map<String, String> small) {
    final out = StringBuffer();
    for (final c in text.replaceAll(' ', '').split('')) {
      final s = small[c];
      if (s == null) return null;
      out.write(s);
    }
    return out.toString();
  }

  /// A matrix goes on one line, as [1, 2; 3, 4], so that it can stand in the
  /// middle of an equation. Other environments keep their lines.
  String _environment() {
    final name = _rawArgument().replaceAll('*', '');
    if (name == 'array') _rawArgument(); // column layout
    final rows = [<String>[]];
    _environments++;
    while (!_done) {
      rows.last.add(_sequence(cell: true));
      if (_next == '&') {
        pos++;
      } else if (s.startsWith(r'\\', pos)) {
        pos += 2;
        pos = RegExp(r'\s*(\[[^\]]*\])?').matchAsPrefix(s, pos)!.end;
        rows.add([]);
      } else if (_peekCommand() == 'end') {
        pos += r'\end'.length;
        _rawArgument();
        break;
      }
    }
    _environments--;
    final filled = rows.where((r) => r.any((c) => c.trim().isNotEmpty));
    if (name.endsWith('matrix') || name == 'array') {
      final (open, close) = switch (name) {
        'vmatrix' => ('|', '|'),
        'array' => ('', ''),
        _ => ('[', ']'),
      };
      final body = filled
          .map((r) => r.map((c) => c.trim()).join(', '))
          .join('; ');
      return '$open$body$close';
    }
    final lines = name == 'cases'
        ? filled.map((r) => r.map((c) => c.trim()).join(', '))
        : filled.map((r) => r.join());
    return '\n${lines.join('\n')}\n';
  }
}

/// Commands that only change the look: dropped, keeping what they apply to.
const _styles = {
  'displaystyle', 'textstyle', 'scriptstyle', 'limits', 'nolimits', //
  'mathrm', 'mathbf', 'mathit', 'mathsf', 'mathcal', 'boldsymbol', 'bm',
  'operatorname', 'boxed', 'cancel', 'overline', 'underline', 'underbrace',
  'overbrace', 'big', 'Big', 'bigg', 'Bigg', 'bigl', 'bigr', 'Bigl', 'Bigr',
  'biggl', 'biggr', 'Biggl', 'Biggr',
};

/// Written out as words, with a space where needed.
const _functions = {
  'sin', 'cos', 'tan', 'sec', 'csc', 'cot', 'arcsin', 'arccos', 'arctan', //
  'sinh', 'cosh', 'tanh', 'coth', 'ln', 'log', 'exp', 'lim', 'max', 'min',
  'sup', 'inf', 'det', 'dim', 'ker', 'gcd', 'deg', 'arg', 'limsup', 'liminf',
  'bmod',
};
const _functionNames = {'bmod': 'mod'};

/// Marks that go on top of the letter before them.
const _accents = {
  'vec': '\u20D7',
  'hat': '\u0302',
  'bar': '\u0304',
  'tilde': '\u0303',
  'dot': '\u0307',
  'ddot': '\u0308',
};

const _blackboard = {
  'R': 'ℝ', 'N': 'ℕ', 'Z': 'ℤ', 'Q': 'ℚ', 'C': 'ℂ', 'P': 'ℙ', //
};

const _superscripts = {
  '0': '⁰', '1': '¹', '2': '²', '3': '³', '4': '⁴', '5': '⁵', '6': '⁶', //
  '7': '⁷', '8': '⁸', '9': '⁹', '+': '⁺', '−': '⁻', '=': '⁼', '(': '⁽',
  ')': '⁾', 'a': 'ᵃ', 'b': 'ᵇ', 'c': 'ᶜ', 'd': 'ᵈ', 'e': 'ᵉ', 'f': 'ᶠ',
  'g': 'ᵍ', 'h': 'ʰ', 'i': 'ⁱ', 'j': 'ʲ', 'k': 'ᵏ', 'l': 'ˡ', 'm': 'ᵐ',
  'n': 'ⁿ', 'o': 'ᵒ', 'p': 'ᵖ', 'r': 'ʳ', 's': 'ˢ', 't': 'ᵗ', 'u': 'ᵘ',
  'v': 'ᵛ', 'w': 'ʷ', 'x': 'ˣ', 'y': 'ʸ', 'z': 'ᶻ', 'T': 'ᵀ',
};

const _subscripts = {
  '0': '₀', '1': '₁', '2': '₂', '3': '₃', '4': '₄', '5': '₅', '6': '₆', //
  '7': '₇', '8': '₈', '9': '₉', '+': '₊', '−': '₋', '=': '₌', '(': '₍',
  ')': '₎', 'a': 'ₐ', 'e': 'ₑ', 'h': 'ₕ', 'i': 'ᵢ', 'j': 'ⱼ', 'k': 'ₖ',
  'l': 'ₗ', 'm': 'ₘ', 'n': 'ₙ', 'o': 'ₒ', 'p': 'ₚ', 'r': 'ᵣ', 's': 'ₛ',
  't': 'ₜ', 'u': 'ᵤ', 'v': 'ᵥ', 'x': 'ₓ',
};

const _symbols = {
  'alpha': 'α', 'beta': 'β', 'gamma': 'γ', 'delta': 'δ', 'epsilon': 'ε', //
  'varepsilon': 'ε', 'zeta': 'ζ', 'eta': 'η', 'theta': 'θ', 'vartheta': 'ϑ',
  'iota': 'ι', 'kappa': 'κ', 'lambda': 'λ', 'mu': 'μ', 'nu': 'ν', 'xi': 'ξ',
  'pi': 'π', 'rho': 'ρ', 'sigma': 'σ', 'tau': 'τ', 'upsilon': 'υ',
  'phi': 'φ', 'varphi': 'φ', 'chi': 'χ', 'psi': 'ψ', 'omega': 'ω',
  'Gamma': 'Γ', 'Delta': 'Δ', 'Theta': 'Θ', 'Lambda': 'Λ', 'Xi': 'Ξ',
  'Pi': 'Π', 'Sigma': 'Σ', 'Phi': 'Φ', 'Psi': 'Ψ', 'Omega': 'Ω',
  'int': '∫', 'iint': '∬', 'iiint': '∭', 'oint': '∮', 'sum': '∑',
  'prod': '∏', 'partial': '∂', 'nabla': '∇', 'infty': '∞',
  'cdot': '·', 'times': '×', 'div': '÷', 'pm': '±', 'mp': '∓', 'ast': '*',
  'circ': '°', 'degree': '°', 'prime': '′', 'bullet': '•',
  'le': '≤', 'leq': '≤', 'ge': '≥', 'geq': '≥', 'ne': '≠', 'neq': '≠',
  'lt': '<', 'gt': '>', 'll': '≪', 'gg': '≫', 'approx': '≈', 'equiv': '≡',
  'sim': '∼', 'cong': '≅', 'propto': '∝',
  'to': '→', 'rightarrow': '→', 'leftarrow': '←', 'leftrightarrow': '↔',
  'longrightarrow': '→', 'mapsto': '↦', 'Rightarrow': '⇒', 'Leftarrow': '⇐',
  'implies': '⇒', 'iff': '⇔', 'Leftrightarrow': '⇔', 'uparrow': '↑',
  'downarrow': '↓',
  'in': '∈', 'notin': '∉', 'subset': '⊂', 'subseteq': '⊆', 'supset': '⊃',
  'supseteq': '⊇', 'cup': '∪', 'cap': '∩', 'emptyset': '∅',
  'varnothing': '∅', 'setminus': '∖', 'forall': '∀', 'exists': '∃',
  'neg': '¬', 'land': '∧', 'wedge': '∧', 'lor': '∨', 'vee': '∨',
  'therefore': '∴', 'because': '∵', 'perp': '⊥', 'parallel': '∥',
  'angle': '∠', 'triangle': '△', 'langle': '⟨', 'rangle': '⟩',
  'lfloor': '⌊', 'rfloor': '⌋', 'lceil': '⌈', 'rceil': '⌉', 'vert': '|',
  'lvert': '|', 'rvert': '|', 'mid': '|', 'Vert': '‖', 'lbrace': '{',
  'rbrace': '}', 'ldots': '…', 'dots': '…', 'cdots': '⋯', 'vdots': '⋮',
  'ell': 'ℓ', 'hbar': 'ℏ', 'quad': '  ', 'qquad': '  ', 'checkmark': '✓',
};
