import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';
import 'package:wegodeliva_ui/wegodeliva_ui.dart';

import '../l10n/generated/app_localizations.dart';

final contentPageProvider =
    FutureProvider.family<({String title, String body}), String>((
      ref,
      slug,
    ) async {
      final data = await ref
          .watch(apiClientProvider)
          .getJson('/app/pages/$slug');
      return (title: data['title'].toString(), body: data['body'].toString());
    });

/// A legal or help page (terms, privacy, FAQ), written in simple Markdown by the admins.
class ContentPageScreen extends ConsumerWidget {
  const ContentPageScreen({super.key, required this.slug});

  final String slug;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final page = ref.watch(contentPageProvider(slug));
    return Scaffold(
      appBar: AppBar(title: Text(page.value?.title ?? '')),
      body: page.when(
        loading: () => WgdStateView.loading(label: l10n.loading),
        error: (_, _) => WgdStateView.error(
          title: l10n.loadFailed,
          retryLabel: l10n.retry,
          onRetry: () => ref.invalidate(contentPageProvider(slug)),
        ),
        data: (p) => SingleChildScrollView(
          padding: const EdgeInsets.all(WgdSpacing.lg),
          child: SimpleMarkdown(p.body),
        ),
      ),
    );
  }
}

/// Shows the small part of Markdown the admin pages use: `#`/`##`/`###` headings, `-` or `*`
/// bullets, `1.` numbered items, blank-line paragraphs and `**bold**`. Anything else is shown as
/// plain text, so nothing an admin writes can break the page.
class SimpleMarkdown extends StatelessWidget {
  const SimpleMarkdown(this.source, {super.key});

  final String source;

  static final _heading = RegExp(r'^(#{1,3})\s+(.*)$');
  static final _bullet = RegExp(r'^\s*[-*]\s+(.*)$');
  static final _numbered = RegExp(r'^\s*(\d+)[.)]\s+(.*)$');
  static final _bold = RegExp(r'\*\*(.+?)\*\*');

  static TextSpan _inline(String text, TextStyle? style) {
    final spans = <TextSpan>[];
    var at = 0;
    for (final m in _bold.allMatches(text)) {
      if (m.start > at) spans.add(TextSpan(text: text.substring(at, m.start)));
      spans.add(
        TextSpan(
          text: m.group(1),
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
      );
      at = m.end;
    }
    if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
    return TextSpan(style: style, children: spans);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final blocks = <Widget>[];
    final paragraph = <String>[];

    void flush() {
      if (paragraph.isEmpty) return;
      blocks.add(
        Padding(
          padding: const EdgeInsets.only(bottom: WgdSpacing.sm),
          child: Text.rich(_inline(paragraph.join(' '), theme.bodyMedium)),
        ),
      );
      paragraph.clear();
    }

    for (final raw in source.split('\n')) {
      final line = raw.trimRight();
      if (line.trim().isEmpty) {
        flush();
        continue;
      }
      final heading = _heading.firstMatch(line);
      final bullet = _bullet.firstMatch(line);
      final numbered = _numbered.firstMatch(line);
      if (heading != null) {
        flush();
        final level = heading.group(1)!.length;
        blocks.add(
          Padding(
            padding: const EdgeInsets.only(
              top: WgdSpacing.sm,
              bottom: WgdSpacing.xs,
            ),
            child: Semantics(
              header: true,
              child: Text.rich(
                _inline(
                  heading.group(2)!,
                  level == 1
                      ? theme.headlineSmall
                      : level == 2
                      ? theme.titleLarge
                      : theme.titleMedium,
                ),
              ),
            ),
          ),
        );
      } else if (bullet != null || numbered != null) {
        flush();
        final marker = bullet != null ? '•' : '${numbered!.group(1)}.';
        final text = bullet != null ? bullet.group(1)! : numbered!.group(2)!;
        blocks.add(
          Padding(
            padding: const EdgeInsets.only(
              left: WgdSpacing.sm,
              bottom: WgdSpacing.xs,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 24, child: Text(marker)),
                Expanded(child: Text.rich(_inline(text, theme.bodyMedium))),
              ],
            ),
          ),
        );
      } else {
        paragraph.add(line.trim());
      }
    }
    flush();
    return SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: blocks,
      ),
    );
  }
}
