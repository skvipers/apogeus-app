import 'ui_strings.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

import 'appearance.dart';
import 'chat_api.dart';
import 'package:url_launcher/url_launcher.dart';

enum AttachmentView { image, markdown, text, download }

String attachmentName(Json item) =>
    (item['filename'] ?? item['name'] ?? item['title'] ?? uiText("Файл"))
        .toString()
        .split(RegExp(r'[/\\]'))
        .last;

AttachmentView attachmentView(Json item) {
  final mime = (item['mime_type'] ?? '')
      .toString()
      .toLowerCase()
      .split(';')
      .first
      .trim();
  final name = attachmentName(item).toLowerCase();
  if (item['kind'] == 'image' ||
      mime.startsWith('image/') ||
      RegExp(r'\.(png|jpe?g|gif|webp|bmp|avif)$').hasMatch(name)) {
    return AttachmentView.image;
  }
  if (mime == 'text/markdown' ||
      mime == 'text/x-markdown' ||
      name.endsWith('.md') ||
      name.endsWith('.markdown')) {
    return AttachmentView.markdown;
  }
  return mime.startsWith('text/')
      ? AttachmentView.text
      : AttachmentView.download;
}

Future<void> openDocumentLink(String url) async {
  final uri = Uri.tryParse(url);
  if (uri == null ||
      !['http', 'https'].contains(uri.scheme) ||
      uri.host.isEmpty) {
    throw FormatException(uiText("Нет корректной ссылки"));
  }
  if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
    throw StateError(uiText("Не удалось открыть ссылку."));
  }
}

Future<void> openMarkdownLink(BuildContext context, String? href,
    {ValueChanged<String>? openProjectFile}) async {
  if (href == null) return;
  try {
    final uri = Uri.parse(href);
    if (openProjectFile != null && !uri.hasScheme && !uri.hasAuthority && uri.path.isNotEmpty) {
      openProjectFile(uri.path);
      return;
    }
    await openDocumentLink(href);
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(uiText("Не удалось открыть ссылку."))));
    }
  }
}

class DocumentMarkdown extends StatelessWidget {
  const DocumentMarkdown(this.data, {super.key});
  final String data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SelectionArea(
        child: MarkdownBody(
      data: data,
      styleSheet: MarkdownStyleSheet.fromTheme(theme).copyWith(
        p: theme.textTheme.bodyLarge?.copyWith(height: 1.55),
        code: theme.textTheme.bodySmall?.copyWith(fontFamily: plexMono),
        blockSpacing: 12,
        tableBorder: TableBorder.all(color: theme.colorScheme.outlineVariant),
        tableHead: theme.textTheme.titleSmall,
        tableBody: theme.textTheme.bodyMedium,
        blockquoteDecoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHigh,
          border: Border(
              left: BorderSide(color: theme.colorScheme.primary, width: 3)),
        ),
        codeblockDecoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainer,
          borderRadius: BorderRadius.circular(4),
        ),
      ),
      imageBuilder: (uri, title, alt) => Text(alt ?? title ?? uri.toString()),
      onTapLink: (_, href, __) => openMarkdownLink(context, href),
    ));
  }
}

Future<void> saveAttachment(Json item, Uint8List bytes) async {
  final path = await FilePicker.platform
      .saveFile(fileName: attachmentName(item), bytes: bytes);
  if (path != null && Platform.isWindows) await File(path).writeAsBytes(bytes);
}

class AttachmentPreview extends StatelessWidget {
  const AttachmentPreview(
      {super.key,
      required this.view,
      required this.bytes,
      required this.onRetry});
  final AttachmentView view;
  final Future<Uint8List> bytes;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
        future: bytes,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
                child: TextButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh),
                    label: Text(uiText("Не удалось загрузить. Повторить"))));
          }
          final data = snapshot.requireData;
          if (view == AttachmentView.image) {
            return InteractiveViewer(
                maxScale: 6,
                child: Center(
                    child: Image.memory(data,
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) =>
                            Text(uiText("Не удалось показать изображение.")))));
          }
          final text = utf8.decode(data, allowMalformed: true);
          return SingleChildScrollView(
              primary: false,
              padding: const EdgeInsets.all(16),
              child: Align(
                  alignment: Alignment.topLeft,
                  child: view == AttachmentView.markdown
                      ? DocumentMarkdown(text)
                      : SelectableText(text)));
        },
      );
}

class AttachmentReader extends StatefulWidget {
  const AttachmentReader(
      {super.key,
      required this.item,
      required this.load,
      this.inDialog = false});
  final Json item;
  final Future<Uint8List> Function() load;
  final bool inDialog;
  @override
  State<AttachmentReader> createState() => _AttachmentReaderState();
}

class _AttachmentReaderState extends State<AttachmentReader> {
  late Future<Uint8List> _bytes = widget.load();
  Future<void> _save() async {
    try {
      final bytes = await _bytes;
      if (mounted) await saveAttachment(widget.item, bytes);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
             SnackBar(content: Text(uiText("Не удалось сохранить файл."))));
      }
    }
  }

  @override
  Widget build(BuildContext context) => Column(children: [
        Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
            child: Row(children: [
              Expanded(
                  child: Text(
                      widget.inDialog
                          ? attachmentName(widget.item)
                          : uiText("Предпросмотр"),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium)),
              IconButton(
                  tooltip: uiText("Сохранить файл"),
                  icon: const Icon(Icons.download_outlined),
                  onPressed: _save),
              if (widget.inDialog)
                IconButton(
                    tooltip: uiText("Закрыть"),
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context)),
            ])),
        const Divider(height: 1),
        Expanded(
            child: AttachmentPreview(
                view: attachmentView(widget.item),
                bytes: _bytes,
                onRetry: () => setState(() => _bytes = widget.load()))),
      ]);
}

Future<void> showAttachmentPreview(
        BuildContext context, Json item, Future<Uint8List> Function() load) =>
    showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860, maxHeight: 720),
          child: AttachmentReader(item: item, load: load, inDialog: true),
        ),
      ),
    );
