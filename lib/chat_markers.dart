import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:markdown/markdown.dart' as md;

const _icons = {
  '⏰': 'alarm',
  '📅': 'calendar',
  '📆': 'calendar',
  '🗓': 'calendar',
  '✅': 'done',
  '☑': 'done',
  '✔': 'done',
  '⚠': 'warning',
  '💡': 'idea',
  '📁': 'folder',
  '📂': 'folder',
  '🗂': 'folder',
};
final _markerPattern = '(${_icons.keys.join('|')})\uFE0F?(?=[ \\t]+\\S)';
final _leadingMarker = RegExp('^$_markerPattern');
bool hasLeadingChatMarker(String text) => _leadingMarker.hasMatch(text);
const chatMarkerTag = 'apogeus-marker';

class ChatMarkerSyntax extends md.InlineSyntax {
  // Markdown has already removed list and heading prefixes. Allow an opening
  // emphasis delimiter too, e.g. **💡 Совет**.
  ChatMarkerSyntax() : super(_markerPattern);

  @override
  bool tryMatch(md.InlineParser parser, [int? startMatchPos]) {
    var start = startMatchPos ?? parser.pos;
    if (start > 0) {
      final previous = parser.source[start - 1];
      if (previous == '*' || previous == '_') {
        final limit = start - 3;
        while (start > 0 &&
            start > limit &&
            parser.source[start - 1] == previous) {
          start--;
        }
      }
    }
    if (start > 0 && parser.source[start - 1] != '\n') return false;
    return super.tryMatch(parser, startMatchPos);
  }

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(md.Element.empty(chatMarkerTag)
      ..attributes['emoji'] = match[0]!
      ..attributes['icon'] = _icons[match[1]]!);
    return true;
  }
}

// Quoted paragraphs are parsed with the same inline syntax as the reply.
// Restore their literal markers before flutter_markdown lays them out.
class LiteralQuoteMarkers extends MarkdownPaddingBuilder {
  @override
  void visitElementBefore(md.Element element) {
    final children = element.children;
    if (children == null) return;
    for (var i = 0; i < children.length; i++) {
      final child = children[i];
      if (child is! md.Element) continue;
      if (child.tag == chatMarkerTag) {
        children[i] = md.Text(child.attributes['emoji']!);
      } else {
        visitElementBefore(child);
      }
    }
  }
}

WidgetSpan _markerSpan(
    BuildContext context, String icon, String emoji, double size) {
  final theme =
      Theme.of(context).brightness == Brightness.dark ? 'midnight' : 'domestic';
  return WidgetSpan(
      alignment: PlaceholderAlignment.middle,
      child: SvgPicture.asset(
        'assets/chat_icons/$theme/$icon.svg',
        width: size,
        height: size,
        semanticsLabel: emoji,
      ));
}

class ChatMarkerBuilder extends MarkdownElementBuilder {
  @override
  Widget visitElementAfterWithContext(BuildContext context, md.Element element,
      TextStyle? preferredStyle, TextStyle? parentStyle) {
    return Text.rich(TextSpan(children: [
      _markerSpan(context, element.attributes['icon']!,
          element.attributes['emoji']!, parentStyle?.fontSize ?? 14),
    ]));
  }
}

class SystemNoteText extends StatelessWidget {
  const SystemNoteText(this.text,
      {super.key, required this.style, this.maxLines});
  final String text;
  final TextStyle style;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final match = _leadingMarker.firstMatch(text);
    final overflow = maxLines == null ? null : TextOverflow.ellipsis;
    if (match == null) {
      return Text(text, style: style, maxLines: maxLines, overflow: overflow);
    }
    return Text.rich(
        TextSpan(children: [
          _markerSpan(
              context, _icons[match[1]]!, match[0]!, style.fontSize ?? 12),
          TextSpan(text: text.substring(match.end)),
        ]),
        style: style,
        maxLines: maxLines,
        overflow: overflow);
  }
}
