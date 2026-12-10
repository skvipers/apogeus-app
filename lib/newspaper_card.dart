import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'newspaper_strings.dart';
import 'ui_strings.dart';
import 'windows_session.dart';

class NewspaperCard extends StatefulWidget {
  const NewspaperCard({
    super.key,
    required this.data,
  });

  final Map<String, dynamic> data;

  @override
  State<NewspaperCard> createState() => _NewspaperCardState();
}

class _NewspaperCardState extends State<NewspaperCard> {
  // Rec.709 luminance B&W with subtle editorial contrast & warm ink tone.
  static const _bwLightMatrix = <double>[
    0.255, 0.858, 0.087, 0, -20,
    0.248, 0.836, 0.085, 0, -21,
    0.236, 0.796, 0.080, 0, -23,
    0,     0,     0,     1, 0,
  ];
  static const _bwDarkMatrix = <double>[
    0.234, 0.787, 0.079, 0, -8,
    0.230, 0.773, 0.078, 0, -9,
    0.220, 0.742, 0.075, 0, -10,
    0,     0,     0,     1, 0,
  ];

  static const _serifFallback = ['Georgia', 'Times New Roman', 'serif'];

  late bool grayscale = widget.data['grayscale_photos'] != false;

  Future<void> _openUrl(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) return;
    await WindowsSession.openExternalUrl(url);
  }

  void _openPhotoLightbox(String url, String photoSource) {
    var localBw = grayscale;
    showDialog<void>(
      context: context,
      builder: (c) => ValueListenableBuilder<String>(
        valueListenable: uiLanguage,
        builder: (c, _, __) => StatefulBuilder(
          builder: (c, setDlg) {
            final caption = newspaperPhotoCaption(photoSource);
            return Dialog(
              backgroundColor: const Color(0xFF181614),
              insetPadding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760, maxHeight: 620),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 8, 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              caption,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: 'Georgia',
                                fontFamilyFallback: _serifFallback,
                                fontStyle: FontStyle.italic,
                                color: Color(0xFFD6D0C4),
                                fontSize: 13,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () => setDlg(() => localBw = !localBw),
                            child: Text(
                              localBw
                                  ? newspaperText('Показать в цвете')
                                  : newspaperText('Ч/Б фильтр'),
                              style: const TextStyle(color: Color(0xFFD4886A)),
                            ),
                          ),
                          IconButton(
                            tooltip: newspaperText('Закрыть'),
                            onPressed: () => Navigator.pop(c),
                            icon: const Icon(Icons.close,
                                color: Color(0xFFD6D0C4)),
                          ),
                        ],
                      ),
                    ),
                    Flexible(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        child: InteractiveViewer(
                          child: localBw
                              ? ColorFiltered(
                                  colorFilter:
                                      const ColorFilter.matrix(_bwDarkMatrix),
                                  child: Image.network(url, fit: BoxFit.contain),
                                )
                              : Image.network(url, fit: BoxFit.contain),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  void _openArticleReader(Map<String, dynamic> article, {required bool isDark}) {
    final paper = isDark ? const Color(0xFF1D1B18) : const Color(0xFFF6F1E7);
    final ink = isDark ? const Color(0xFFEDE8DF) : const Color(0xFF1B1917);
    final muted = isDark ? const Color(0xFFA8A29E) : const Color(0xFF57534E);
    final accent = isDark ? const Color(0xFFD4886A) : const Color(0xFF8B2626);
    final url = (article['url'] as String?)?.trim() ?? '';
    final imageUrl = (article['image_url'] as String?)?.trim() ?? '';

    showDialog<void>(
      context: context,
      builder: (c) => ValueListenableBuilder<String>(
        valueListenable: uiLanguage,
        builder: (c, _, __) {
          final resolved = newspaperResolveArticle(article);
          final headline = resolved.headline;
          final summary = resolved.summary;
          final source = resolved.source;
          final kicker = newspaperKicker(article, isLead: false);

          return Dialog(
            backgroundColor: paper,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(3),
              side: BorderSide(color: ink.withOpacity(0.25)),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 580, maxHeight: 620),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        if (kicker.isNotEmpty)
                          Text(
                            kicker,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.2,
                              color: accent,
                            ),
                          ),
                        const Spacer(),
                        IconButton(
                          tooltip: newspaperText('Закрыть'),
                          visualDensity: VisualDensity.compact,
                          onPressed: () => Navigator.pop(c),
                          icon: Icon(Icons.close, size: 18, color: muted),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    SelectableText(
                      headline,
                      style: TextStyle(
                        fontFamily: 'Georgia',
                        fontFamilyFallback: _serifFallback,
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        height: 1.15,
                        color: ink,
                      ),
                    ),
                    if (source.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        source,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: muted,
                        ),
                      ),
                    ],
                    if (imageUrl.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      _framedPhoto(
                        url: imageUrl,
                        height: 220,
                        photoSource: source,
                        ink: ink,
                        muted: muted,
                        paper: paper,
                        isDark: isDark,
                      ),
                    ],
                    if (summary.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      SelectableText(
                        summary,
                        style: TextStyle(
                          fontFamily: 'Georgia',
                          fontFamilyFallback: _serifFallback,
                          fontSize: 15,
                          height: 1.55,
                          color: ink.withOpacity(0.92),
                        ),
                      ),
                    ],
                    if (url.isNotEmpty) ...[
                      const SizedBox(height: 18),
                      Align(
                        alignment: Alignment.centerRight,
                        child: OutlinedButton.icon(
                          onPressed: () => _openUrl(url),
                          icon: const Icon(Icons.open_in_new, size: 15),
                          label: Text(newspaperText('Читать оригинал')),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _framedPhoto({
    required String url,
    required double height,
    required String photoSource,
    required Color ink,
    required Color muted,
    required Color paper,
    required bool isDark,
  }) {
    final matrix = isDark ? _bwDarkMatrix : _bwLightMatrix;
    final caption = newspaperPhotoCaption(photoSource);
    return Image.network(
      url,
      height: height,
      width: double.infinity,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => const SizedBox.shrink(),
      frameBuilder: (context, child, frame, wasSync) {
        final content = frame != null
            ? (grayscale
                ? ColorFiltered(
                    colorFilter: ColorFilter.matrix(matrix),
                    child: child,
                  )
                : child)
            : SizedBox(
                height: height,
                width: double.infinity,
                child: CustomPaint(
                  painter: _HatchPlaceholderPainter(ink.withOpacity(0.10)),
                ),
              );
        return InkWell(
          onTap:
              frame != null ? () => _openPhotoLightbox(url, photoSource) : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: paper,
                  border: Border.all(
                    color: ink.withOpacity(isDark ? 0.30 : 0.28),
                    width: 0.8,
                  ),
                ),
                child: content,
              ),
              if (caption.isNotEmpty && frame != null) ...[
                const SizedBox(height: 4),
                Text(
                  caption,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'Georgia',
                    fontFamilyFallback: _serifFallback,
                    fontStyle: FontStyle.italic,
                    fontSize: 11,
                    color: muted,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _dropCapParagraph(
    String text, {
    required Color ink,
    required Color accent,
    required int maxLines,
  }) {
    final trimmed = text.trim();
    if (trimmed.length < 24) {
      return Text(
        trimmed,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontFamily: 'Georgia',
          fontFamilyFallback: _serifFallback,
          fontSize: 14,
          height: 1.48,
          color: ink.withOpacity(0.92),
        ),
      );
    }
    final first = trimmed.substring(0, 1);
    final rest = trimmed.substring(1);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(right: 7, top: 1),
          child: Text(
            first,
            style: TextStyle(
              fontFamily: 'Georgia',
              fontFamilyFallback: _serifFallback,
              fontSize: 38,
              fontWeight: FontWeight.w700,
              height: 0.88,
              color: accent,
            ),
          ),
        ),
        Expanded(
          child: Text(
            rest,
            maxLines: maxLines,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'Georgia',
              fontFamilyFallback: _serifFallback,
              fontSize: 14,
              height: 1.48,
              color: ink.withOpacity(0.92),
            ),
          ),
        ),
      ],
    );
  }

  Widget _masthead({
    required String title,
    required String subtitle,
    required String dateHeader,
    required dynamic issueNum,
    required bool hasAnyPhoto,
    required bool wide,
    required Color ink,
    required Color muted,
    required Color ruleHeavy,
    required Color ruleHair,
    required Color accent,
  }) {
    final issueStr = newspaperIssueLabel(issueNum);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(height: 3, color: ruleHeavy),
        const SizedBox(height: 2.5),
        Container(height: 0.8, color: ruleHair),
        const SizedBox(height: 10),
        if (wide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // Left ear
              Container(
                width: 112,
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
                decoration: BoxDecoration(
                  border: Border.all(color: ruleHair, width: 0.8),
                ),
                child: Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: 'Georgia',
                    fontFamilyFallback: _serifFallback,
                    fontStyle: FontStyle.italic,
                    fontSize: 10.5,
                    height: 1.25,
                    color: muted,
                  ),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Text(
                    title,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: 'Georgia',
                      fontFamilyFallback: _serifFallback,
                      fontSize: 36,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.8,
                      color: ink,
                      height: 1.05,
                    ),
                  ),
                ),
              ),
              // Right ear
              Container(
                width: 112,
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
                decoration: BoxDecoration(
                  border: Border.all(color: ruleHair, width: 0.8),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      issueStr,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.9,
                        color: accent,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      newspaperText('ЛИЧНОЕ ИЗДАНИЕ'),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 9,
                        letterSpacing: 0.6,
                        color: muted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          )
        else
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: 'Georgia',
              fontFamilyFallback: _serifFallback,
              fontSize: 28,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
              color: ink,
              height: 1.08,
            ),
          ),
        const SizedBox(height: 10),
        Container(height: 0.8, color: ruleHair),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(
            children: [
              if (!wide) ...[
                Text(
                  issueStr,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                    color: accent,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text('·', style: TextStyle(fontSize: 12, color: muted)),
                ),
              ],
              Expanded(
                child: Text(
                  dateHeader,
                  textAlign: wide ? TextAlign.center : TextAlign.left,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.1,
                    color: muted,
                  ),
                ),
              ),
              if (hasAnyPhoto)
                InkWell(
                  onTap: () => setState(() => grayscale = !grayscale),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text(
                      grayscale
                          ? newspaperText('ФОТО: Ч/Б')
                          : newspaperText('ФОТО: ЦВЕТ'),
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.9,
                        color: accent,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        Container(height: 2.5, color: ruleHeavy),
      ],
    );
  }

  Widget _leadSection({
    required Map<String, dynamic> lead,
    required bool wide,
    required Color ink,
    required Color muted,
    required Color accent,
    required Color paper,
    required bool isDark,
  }) {
    final resolved = newspaperResolveArticle(lead);
    final headline = resolved.headline;
    final summary = resolved.summary;
    final source = resolved.source;
    final url = (lead['url'] as String?)?.trim() ?? '';
    final imageUrl = (lead['image_url'] as String?)?.trim() ?? '';
    final kicker = newspaperKicker(lead, isLead: true);

    final textBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (kicker.isNotEmpty) ...[
          Text(
            kicker,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.3,
              color: accent,
            ),
          ),
          const SizedBox(height: 5),
        ],
        InkWell(
          onTap: () => _openArticleReader(lead, isDark: isDark),
          child: Text(
            headline,
            style: TextStyle(
              fontFamily: 'Georgia',
              fontFamilyFallback: _serifFallback,
              fontSize: wide ? 25 : 21,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.3,
              color: ink,
              height: 1.12,
            ),
          ),
        ),
        const SizedBox(height: 8),
        if (summary.isNotEmpty)
          _dropCapParagraph(summary, ink: ink, accent: accent, maxLines: 6),
        const SizedBox(height: 8),
        _byline(
          source: source,
          url: url,
          onRead: () => _openArticleReader(lead, isDark: isDark),
          muted: muted,
          accent: accent,
        ),
      ],
    );

    if (wide && imageUrl.isNotEmpty) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 11, child: textBlock),
          const SizedBox(width: 18),
          Expanded(
            flex: 9,
            child: _framedPhoto(
              url: imageUrl,
              height: 188,
              photoSource: source,
              ink: ink,
              muted: muted,
              paper: paper,
              isDark: isDark,
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        textBlock,
        if (imageUrl.isNotEmpty) ...[
          const SizedBox(height: 12),
          _framedPhoto(
            url: imageUrl,
            height: 185,
            photoSource: source,
            ink: ink,
            muted: muted,
            paper: paper,
            isDark: isDark,
          ),
        ],
      ],
    );
  }

  Widget _byline({
    required String source,
    required String url,
    required VoidCallback onRead,
    required Color muted,
    required Color accent,
  }) {
    return Wrap(
      spacing: 8,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (source.isNotEmpty)
          Text(
            source,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: muted,
            ),
          ),
        InkWell(
          onTap: onRead,
          child: Text(
            newspaperText('Читать →'),
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: accent,
            ),
          ),
        ),
        if (url.isNotEmpty)
          InkWell(
            onTap: () => _openUrl(url),
            child: Text(
              newspaperText('Оригинал ↗'),
              style: TextStyle(
                fontSize: 11,
                color: muted,
              ),
            ),
          ),
      ],
    );
  }

  Widget _secondaryArticle({
    required Map<String, dynamic> article,
    required Color ink,
    required Color muted,
    required Color accent,
    required Color paper,
    required bool isDark,
  }) {
    final resolved = newspaperResolveArticle(article);
    final headline = resolved.headline;
    final summary = resolved.summary;
    final source = resolved.source;
    final url = (article['url'] as String?)?.trim() ?? '';
    final imageUrl = (article['image_url'] as String?)?.trim() ?? '';
    final kicker = newspaperKicker(article, isLead: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (kicker.isNotEmpty) ...[
          Text(
            kicker,
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.1,
              color: accent,
            ),
          ),
          const SizedBox(height: 3),
        ],
        InkWell(
          onTap: () => _openArticleReader(article, isDark: isDark),
          child: Text(
            headline,
            style: TextStyle(
              fontFamily: 'Georgia',
              fontFamilyFallback: _serifFallback,
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: ink,
              height: 1.18,
            ),
          ),
        ),
        if (imageUrl.isNotEmpty) ...[
          const SizedBox(height: 8),
          _framedPhoto(
            url: imageUrl,
            height: 112,
            photoSource: '',
            ink: ink,
            muted: muted,
            paper: paper,
            isDark: isDark,
          ),
        ],
        if (summary.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            summary,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'Georgia',
              fontFamilyFallback: _serifFallback,
              fontSize: 13,
              color: ink.withOpacity(0.88),
              height: 1.42,
            ),
          ),
        ],
        const SizedBox(height: 6),
        _byline(
          source: source,
          url: url,
          onRead: () => _openArticleReader(article, isDark: isDark),
          muted: muted,
          accent: accent,
        ),
      ],
    );
  }

  Widget _briefColumn({
    required List<Map<String, dynamic>> briefs,
    required Color ink,
    required Color muted,
    required Color accent,
    required Color ruleHair,
    required bool isDark,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.only(bottom: 5),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: accent, width: 1.5)),
          ),
          child: Text(
            newspaperText('КОРОТКО'),
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.4,
              color: accent,
            ),
          ),
        ),
        const SizedBox(height: 8),
        for (var i = 0; i < briefs.length; i++) ...[
          if (i > 0)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Divider(height: 1, color: ruleHair.withOpacity(0.55)),
            ),
          Builder(
            builder: (_) {
              final resolved = newspaperResolveArticle(briefs[i]);
              return InkWell(
                onTap: () => _openArticleReader(briefs[i], isDark: isDark),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 6, right: 8),
                          child: Transform.rotate(
                            angle: math.pi / 4,
                            child: Container(
                              width: 5,
                              height: 5,
                              color: accent,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            resolved.headline,
                            style: TextStyle(
                              fontFamily: 'Georgia',
                              fontFamilyFallback: _serifFallback,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: ink,
                              height: 1.22,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (resolved.summary.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        resolved.summary,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'Georgia',
                          fontFamilyFallback: _serifFallback,
                          fontSize: 12,
                          color: ink.withOpacity(0.84),
                          height: 1.38,
                        ),
                      ),
                    ],
                    if (resolved.source.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        resolved.source.toUpperCase(),
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.7,
                          color: muted,
                        ),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: uiLanguage,
      builder: (context, _, __) {
        final dark = Theme.of(context).brightness == Brightness.dark;
        final paper = dark ? const Color(0xFF1C1A17) : const Color(0xFFF6F1E7);
        final ink = dark ? const Color(0xFFEDE8DF) : const Color(0xFF1B1917);
        final muted = dark ? const Color(0xFFA8A29E) : const Color(0xFF57534E);
        final ruleHeavy =
            dark ? const Color(0xFFA8A29E) : const Color(0xFF1F1C18);
        final ruleHair =
            dark ? const Color(0xFF4B4640) : const Color(0xFF8C857B);
        final accent = dark ? const Color(0xFFD4886A) : const Color(0xFF8B2626);

        final title = (widget.data['title'] as String?)?.trim();
        final masthead =
            (title != null && title.isNotEmpty) ? title : 'Apogeus Times';
        final subtitle = newspaperSubtitle(widget.data);
        final dateHeader = newspaperDateHeader(widget.data);
        final issueNum = widget.data['issue_number'];
        final articles = ((widget.data['articles'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        if (articles.isEmpty) return const SizedBox.shrink();

        final hasAnyPhoto = articles.any((a) =>
            a['image_url'] is String && (a['image_url'] as String).isNotEmpty);
        final lead = articles.first;
        final rest = articles.length > 1
            ? articles.sublist(1)
            : const <Map<String, dynamic>>[];

        return Container(
          constraints: const BoxConstraints(maxWidth: 700),
          decoration: BoxDecoration(
            color: paper,
            borderRadius: BorderRadius.circular(2),
            border: Border.all(color: ruleHair.withOpacity(0.75), width: 0.9),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(dark ? 0.34 : 0.10),
                blurRadius: 14,
                offset: const Offset(0, 4),
              ),
              BoxShadow(
                color: ruleHair.withOpacity(dark ? 0.35 : 0.40),
                offset: const Offset(2, 2),
              ),
            ],
          ),
          child: Stack(
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: _NewsprintTexturePainter(isDark: dark),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 18, 24, 16),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final wide = constraints.maxWidth >= 480;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _masthead(
                          title: masthead,
                          subtitle: subtitle,
                          dateHeader: dateHeader,
                          issueNum: issueNum,
                          hasAnyPhoto: hasAnyPhoto,
                          wide: wide,
                          ink: ink,
                          muted: muted,
                          ruleHeavy: ruleHeavy,
                          ruleHair: ruleHair,
                          accent: accent,
                        ),
                        const SizedBox(height: 16),
                        _leadSection(
                          lead: lead,
                          wide: wide,
                          ink: ink,
                          muted: muted,
                          accent: accent,
                          paper: paper,
                          isDark: dark,
                        ),
                        if (rest.isNotEmpty) ...[
                          const SizedBox(height: 16),
                          Container(
                              height: 1.2, color: ruleHeavy.withOpacity(0.75)),
                          const SizedBox(height: 14),
                          _lowerGrid(
                            rest: rest,
                            wide: wide,
                            ink: ink,
                            muted: muted,
                            accent: accent,
                            ruleHair: ruleHair,
                            paper: paper,
                            isDark: dark,
                          ),
                        ],
                        const SizedBox(height: 16),
                        Container(height: 0.8, color: ruleHair),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 5),
                          child: Text(
                            newspaperFooterText(masthead, issueNum),
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.4,
                              color: muted,
                            ),
                          ),
                        ),
                        Container(height: 2, color: ruleHeavy),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _lowerGrid({
    required List<Map<String, dynamic>> rest,
    required bool wide,
    required Color ink,
    required Color muted,
    required Color accent,
    required Color ruleHair,
    required Color paper,
    required bool isDark,
  }) {
    if (!wide) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < rest.length; i++) ...[
            if (i > 0) ...[
              const SizedBox(height: 12),
              Divider(height: 1, color: ruleHair.withOpacity(0.6)),
              const SizedBox(height: 12),
            ],
            _secondaryArticle(
              article: rest[i],
              ink: ink,
              muted: muted,
              accent: accent,
              paper: paper,
              isDark: isDark,
            ),
          ],
        ],
      );
    }

    // 3+ secondary stories -> asymmetric 62/38 split (feature column + "КОРОТКО" rail)
    if (rest.length >= 3) {
      final withPhoto = rest
          .where((a) =>
              a['image_url'] is String && (a['image_url'] as String).isNotEmpty)
          .toList();
      final withoutPhoto = rest
          .where((a) =>
              a['image_url'] is! String || (a['image_url'] as String).isEmpty)
          .toList();
      final features = <Map<String, dynamic>>[];
      final briefs = <Map<String, dynamic>>[];
      if (withPhoto.isNotEmpty) {
        features.add(withPhoto.first);
        briefs.addAll(withPhoto.skip(1));
        briefs.addAll(withoutPhoto);
      } else {
        features.add(rest.first);
        briefs.addAll(rest.skip(1));
      }
      if (briefs.length > 3) {
        features.add(briefs.removeAt(0));
      }
      return IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 62,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < features.length; i++) ...[
                    if (i > 0) ...[
                      const SizedBox(height: 12),
                      Divider(height: 1, color: ruleHair.withOpacity(0.6)),
                      const SizedBox(height: 12),
                    ],
                    _secondaryArticle(
                      article: features[i],
                      ink: ink,
                      muted: muted,
                      accent: accent,
                      paper: paper,
                      isDark: isDark,
                    ),
                  ],
                ],
              ),
            ),
            Container(
              width: 0.8,
              margin: const EdgeInsets.symmetric(horizontal: 16),
              color: ruleHair.withOpacity(0.75),
            ),
            Expanded(
              flex: 38,
              child: _briefColumn(
                briefs: briefs,
                ink: ink,
                muted: muted,
                accent: accent,
                ruleHair: ruleHair,
                isDark: isDark,
              ),
            ),
          ],
        ),
      );
    }

    if (rest.length == 2) {
      return IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _secondaryArticle(
                article: rest[0],
                ink: ink,
                muted: muted,
                accent: accent,
                paper: paper,
                isDark: isDark,
              ),
            ),
            Container(
              width: 0.8,
              margin: const EdgeInsets.symmetric(horizontal: 16),
              color: ruleHair.withOpacity(0.75),
            ),
            Expanded(
              child: _secondaryArticle(
                article: rest[1],
                ink: ink,
                muted: muted,
                accent: accent,
                paper: paper,
                isDark: isDark,
              ),
            ),
          ],
        ),
      );
    }

    return _secondaryArticle(
      article: rest.first,
      ink: ink,
      muted: muted,
      accent: accent,
      paper: paper,
      isDark: isDark,
    );
  }
}

class _NewsprintTexturePainter extends CustomPainter {
  const _NewsprintTexturePainter({required this.isDark});
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final rng = math.Random(42);
    final dotPaint = Paint()
      ..color = (isDark ? Colors.white : Colors.black)
          .withOpacity(isDark ? 0.022 : 0.028);
    final count = ((size.width * size.height) / 1400).clamp(120, 650).round();
    for (var i = 0; i < count; i++) {
      final x = rng.nextDouble() * size.width;
      final y = rng.nextDouble() * size.height;
      canvas.drawRect(Rect.fromLTWH(x, y, 1.2, 1.2), dotPaint);
    }
    final vignette = Paint()
      ..shader = RadialGradient(
        radius: 0.95,
        colors: [
          Colors.transparent,
          Colors.black.withOpacity(isDark ? 0.14 : 0.045),
        ],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, vignette);
  }

  @override
  bool shouldRepaint(covariant _NewsprintTexturePainter old) =>
      old.isDark != isDark;
}

class _HatchPlaceholderPainter extends CustomPainter {
  const _HatchPlaceholderPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 1;
    for (double x = -size.height; x < size.width; x += 10) {
      canvas.drawLine(
        Offset(x, size.height),
        Offset(x + size.height, 0),
        p,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _HatchPlaceholderPainter old) =>
      old.color != color;
}
