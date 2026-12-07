/// Native syntax tokens with Flutter-owned colors, fonts and selection.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'syntax_highlighter.dart';
export 'syntax_highlighter.dart' show SyntaxHighlighter, HighlightLease;

const Map<String, String> _aliases = {
  'sh': 'bash',
  'zsh': 'bash',
  'shell-session': 'shell',
  'console': 'shell',
  'ps1': 'powershell',
  'pwsh': 'powershell',
  'py': 'python',
  'py3': 'python',
  'js': 'javascript',
  'jsx': 'javascript',
  'mjs': 'javascript',
  'cjs': 'javascript',
  'ts': 'typescript',
  'tsx': 'typescript',
  'rs': 'rust',
  'yml': 'yaml',
  'html': 'xml',
  'svg': 'xml',
  'md': 'markdown',
  'c++': 'cpp',
  'cc': 'cpp',
  'h': 'cpp',
  'hpp': 'cpp',
  'cs': 'csharp',
  'rb': 'ruby',
  'kt': 'kotlin',
  'golang': 'go',
  'patch': 'diff',
  'make': 'makefile',
  'dockerfile': 'dockerfile',
  'docker': 'dockerfile',
  'toml': 'ini',
  'conf': 'ini',
  'cfg': 'ini',
};

const _languages = {
  'bash',
  'c',
  'cmake',
  'cpp',
  'csharp',
  'css',
  'dart',
  'diff',
  'dockerfile',
  'go',
  'ini',
  'java',
  'javascript',
  'json',
  'kotlin',
  'lua',
  'makefile',
  'markdown',
  'php',
  'powershell',
  'python',
  'ruby',
  'rust',
  'scala',
  'shell',
  'sql',
  'swift',
  'typescript',
  'xml',
  'yaml',
};

/// The explicit grammar selected by a fence. Unknown sources stay plain.
String? resolveLanguage(String info) {
  final head = info.trim().split(RegExp(r'[\s,:]')).first.toLowerCase();
  final name = _aliases[head] ?? head;
  return _languages.contains(name) ? name : null;
}

List<Color> _palette(Brightness brightness) => brightness == Brightness.dark
    ? const [
        Color(0x00000000),
        Color(0xFFF07A8A),
        Color(0xFFD9A054),
        Color(0xFF8EB0F0),
        Color(0xFF5BC4AF),
        Color(0xFFD9A054),
        Color(0xFF8A8177),
        Color(0xFF8FA3CE),
        Color(0xFF938D82),
      ]
    : const [
        Color(0x00000000),
        Color(0xFFAD3445),
        Color(0xFF96540A),
        Color(0xFF2B5CB8),
        Color(0xFF0E7264),
        Color(0xFF96540A),
        Color(0xFF8C8579),
        Color(0xFF5F6E8C),
        Color(0xFF6F6A60),
      ];

/// Apply native semantic runs without parsing source on the UI isolate.
/// Until tokens arrive, the exact source remains selectable and copyable.
TextSpan highlightCode({
  required String code,
  required String language,
  required TextStyle base,
  required Brightness brightness,
  bool allowItalic = true,
  Uint32List? runs,
}) {
  final lang = resolveLanguage(language);
  return highlightRange(
    code: code,
    start: 0,
    end: code.length,
    runs:
        runs ??
        (lang == null ? null : SyntaxHighlighter.shared.peek(code, lang)),
    base: base,
    brightness: brightness,
    allowItalic: allowItalic,
  );
}

/// [code] from [start] to [end] coloured by [runs], the native runs of the
/// whole of [code], so a long source can be laid out a line at a time from
/// one parse. Plain when the runs are missing or are not [code]'s.
TextSpan highlightRange({
  required String code,
  required int start,
  required int end,
  required Uint32List? runs,
  required TextStyle base,
  required Brightness brightness,
  bool allowItalic = true,
}) {
  final plain = TextSpan(text: code.substring(start, end), style: base);
  if (runs == null ||
      runs.isEmpty ||
      runs.length.isOdd ||
      runs[runs.length - 2] != code.length) {
    return plain;
  }
  // The first run ending past [start]: run ends only grow.
  var low = 0, high = runs.length ~/ 2;
  while (low < high) {
    final mid = (low + high) ~/ 2;
    if (runs[mid * 2] <= start) {
      low = mid + 1;
    } else {
      high = mid;
    }
  }
  final colors = _palette(brightness);
  final children = <TextSpan>[];
  var from = low == 0 ? 0 : runs[low * 2 - 2];
  for (var i = low * 2; i < runs.length && from < end; i += 2) {
    final to = runs[i], role = runs[i + 1], color = role & 255;
    if (to <= from || to > code.length || color >= colors.length) return plain;
    final piece = code.substring(math.max(from, start), math.min(to, end));
    if (piece.isNotEmpty) {
      children.add(
        TextSpan(
          text: piece,
          style: TextStyle(
            color: color == 0 ? null : colors[color],
            fontWeight: role & 256 == 0 ? null : FontWeight.w600,
            fontStyle: allowItalic && role & 512 != 0
                ? FontStyle.italic
                : FontStyle.normal,
          ),
        ),
      );
    }
    from = to;
  }
  return TextSpan(style: base, children: children);
}

/// The native highlight runs of one source: at once when they are cached,
/// otherwise when the highlighter answers, which [onLoaded] reports. Owned by
/// one state, which calls [dispose].
class HighlightRuns {
  /// Creates a loader that calls [onLoaded] when runs arrive later.
  HighlightRuns(this.onLoaded);

  /// Called when runs requested by [load] arrive after it returned.
  final VoidCallback onLoaded;

  HighlightLease? _lease;

  /// The runs of the source last loaded, once known; null for plain text.
  Uint32List? runs;

  /// Starts on [code] as [language], dropping any earlier request.
  void load(String code, String language) {
    _lease?.release();
    _lease = null;
    final grammar = resolveLanguage(language);
    runs = grammar == null
        ? null
        : SyntaxHighlighter.shared.peek(code, grammar);
    if (grammar == null || runs != null) return;
    final lease = _lease = SyntaxHighlighter.shared.request(code, grammar);
    lease.result.then((loaded) {
      if (identical(_lease, lease) && loaded.isNotEmpty) {
        runs = loaded;
        onLoaded();
      }
    });
  }

  /// Drops the request.
  void dispose() {
    _lease?.release();
    _lease = null;
  }
}

/// Shared code renderer for fences, file previews and both diff surfaces.
class HighlightedCode extends StatefulWidget {
  const HighlightedCode({
    super.key,
    required this.code,
    required this.language,
    required this.base,
    required this.brightness,
    this.allowItalic = true,
  });
  final String code;
  final String language;
  final TextStyle base;
  final Brightness brightness;
  final bool allowItalic;
  @override
  State<HighlightedCode> createState() => _HighlightedCodeState();
}

class _HighlightedCodeState extends State<HighlightedCode> {
  late final HighlightRuns _runs = HighlightRuns(() {
    if (mounted) setState(() => _span = null);
  });
  TextSpan? _span;

  @override
  void initState() {
    super.initState();
    _runs.load(widget.code, widget.language);
  }

  @override
  void didUpdateWidget(HighlightedCode old) {
    super.didUpdateWidget(old);
    if (old.base != widget.base ||
        old.brightness != widget.brightness ||
        old.allowItalic != widget.allowItalic) {
      _span = null;
    }
    if (old.code != widget.code || old.language != widget.language) {
      _span = null;
      _runs.load(widget.code, widget.language);
    }
  }

  @override
  void dispose() {
    _runs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text.rich(
    _span ??= highlightCode(
      code: widget.code,
      language: widget.language,
      base: widget.base,
      brightness: widget.brightness,
      allowItalic: widget.allowItalic,
      runs: _runs.runs,
    ),
  );
}
