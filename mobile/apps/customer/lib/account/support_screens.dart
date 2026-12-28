import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';
import 'package:wegodeliva_ui/wegodeliva_ui.dart';

import '../chat/chat_screen.dart';
import '../l10n/generated/app_localizations.dart';
import '../update/update_gate.dart';
import 'account_repository.dart';

/// The most photos a ticket takes (server: `app.max_ticket_photos`).
const maxTicketPhotos = 5;

abstract final class SupportRoutes {
  static const home = '/support';
  static const tickets = '/support/tickets';
  static String ticket(String id) => '/support/tickets/$id';

  /// The report form, optionally about one order.
  static String report({String? orderCode, String? category}) => Uri(
    path: '/support/report',
    queryParameters: {'order': ?orderCode, 'category': ?category},
  ).toString();
}

String categoryLabel(AppLocalizations l10n, String category) =>
    switch (category) {
      'order' => l10n.categoryOrder,
      'payment' => l10n.categoryPayment,
      'delivery' => l10n.categoryDelivery,
      'booking' => l10n.categoryBooking,
      'parcel' => l10n.categoryParcel,
      'account' => l10n.categoryAccount,
      'wallet' => l10n.categoryWallet,
      _ => l10n.categoryOther,
    };

String ticketStatusLabel(AppLocalizations l10n, String status) =>
    switch (status) {
      'resolved' || 'closed' => l10n.ticketResolved,
      'in_progress' => l10n.ticketInProgress,
      _ => l10n.ticketOpen,
    };

/// Help and support (spec 09 §9.7): WhatsApp, FAQ, report a problem, my tickets.
class SupportScreen extends ConsumerWidget {
  const SupportScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final settings = ref.watch(appSettingsProvider).value;
    final whatsapp = settings?.support.whatsapp;
    final email = settings?.support.email;
    final hasFaq = settings?.pages.any((p) => p.slug == 'faq') ?? false;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.supportTitle)),
      body: ListView(
        children: [
          ListTile(
            leading: const Icon(Icons.support_agent),
            title: Text(l10n.chatWithSupport),
            subtitle: Text(l10n.chatWithSupportHelp),
            onTap: () => openSupportChat(context, ref),
          ),
          if (whatsapp != null && whatsapp.isNotEmpty)
            ListTile(
              leading: const Icon(Icons.chat_outlined),
              title: Text(l10n.chatOnWhatsApp),
              subtitle: Text(whatsapp),
              onTap: () => ref.read(linkOpenerProvider)(
                Uri.parse(
                  'https://wa.me/${whatsapp.replaceAll(RegExp(r'\D'), '')}',
                ),
              ),
            ),
          if (email != null && email.isNotEmpty)
            ListTile(
              leading: const Icon(Icons.mail_outline),
              title: Text(l10n.emailSupport),
              subtitle: Text(email),
              onTap: () => ref.read(linkOpenerProvider)(
                Uri(scheme: 'mailto', path: email),
              ),
            ),
          if (hasFaq)
            ListTile(
              leading: const Icon(Icons.help_outline),
              title: Text(l10n.faqTitle),
              onTap: () => context.push('/pages/faq'),
            ),
          ListTile(
            leading: const Icon(Icons.report_problem_outlined),
            title: Text(l10n.reportProblem),
            onTap: () => context.push(SupportRoutes.report()),
          ),
          ListTile(
            leading: const Icon(Icons.confirmation_number_outlined),
            title: Text(l10n.myTickets),
            onTap: () => context.push(SupportRoutes.tickets),
          ),
        ],
      ),
    );
  }
}

/// "Report a problem" (spec 09 §9.7): category, order, message and photos make a ticket.
class ReportProblemScreen extends ConsumerStatefulWidget {
  const ReportProblemScreen({super.key, this.orderCode, this.category});

  final String? orderCode;
  final String? category;

  @override
  ConsumerState<ReportProblemScreen> createState() =>
      _ReportProblemScreenState();
}

class _ReportProblemScreenState extends ConsumerState<ReportProblemScreen> {
  final _message = TextEditingController();
  late String _category =
      widget.category ?? (widget.orderCode == null ? 'other' : 'order');
  final _photos = <({PickedPhoto photo, String? path})>[];
  bool _sending = false;
  String? _messageError;
  String? _error;

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  Future<void> _addPhoto() async {
    final picked = await ref.read(photoPickerProvider)();
    if (picked == null || !mounted) return;
    setState(() => _photos.add((photo: picked, path: null)));
  }

  Future<void> _send() async {
    final l10n = AppLocalizations.of(context);
    final message = _message.text.trim();
    if (message.length < 10) {
      setState(() => _messageError = l10n.problemTooShort);
      return;
    }
    setState(() {
      _sending = true;
      _messageError = null;
      _error = null;
    });
    try {
      final upload = ref.read(photoUploaderProvider);
      // Photos already sent on an earlier try are not sent again.
      for (var i = 0; i < _photos.length; i++) {
        if (_photos[i].path == null) {
          final path = await upload('support_photo', _photos[i].photo);
          _photos[i] = (photo: _photos[i].photo, path: path);
        }
      }
      final ticket = await ref
          .read(accountRepositoryProvider)
          .openTicket(
            category: _category,
            message: message,
            orderCode: widget.orderCode,
            photoPaths: [for (final p in _photos) p.path!],
          );
      if (!mounted) return;
      ref.invalidate(ticketsProvider);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l10n.problemReported)));
      context.pushReplacement(SupportRoutes.ticket(ticket.id));
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = e.code == 'network_error'
            ? l10n.networkError
            : e.error.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final categories =
        ref.watch(appSettingsProvider).value?.supportCategories ??
        const <String>[];
    final options = {...categories, _category}.toList();

    return Scaffold(
      appBar: AppBar(title: Text(l10n.reportProblem)),
      body: ListView(
        padding: const EdgeInsets.all(WgdSpacing.md),
        children: [
          if (widget.orderCode != null) ...[
            Text(l10n.aboutOrder(widget.orderCode!)),
            const SizedBox(height: WgdSpacing.md),
          ],
          DropdownButtonFormField<String>(
            initialValue: _category,
            decoration: InputDecoration(labelText: l10n.categoryLabel),
            items: [
              for (final c in options)
                DropdownMenuItem(value: c, child: Text(categoryLabel(l10n, c))),
            ],
            onChanged: (c) => setState(() => _category = c ?? _category),
          ),
          const SizedBox(height: WgdSpacing.md),
          TextField(
            controller: _message,
            minLines: 4,
            maxLines: 8,
            maxLength: 2000,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              labelText: l10n.problemLabel,
              errorText: _messageError,
            ),
          ),
          Wrap(
            spacing: WgdSpacing.sm,
            runSpacing: WgdSpacing.sm,
            children: [
              for (final (i, _) in _photos.indexed)
                InputChip(
                  avatar: const Icon(Icons.image_outlined),
                  label: Text(l10n.photoNumber(i + 1)),
                  onDeleted: _sending
                      ? null
                      : () => setState(() => _photos.removeAt(i)),
                  deleteButtonTooltipMessage: l10n.removePhoto(i + 1),
                ),
              if (_photos.length < maxTicketPhotos)
                ActionChip(
                  avatar: const Icon(Icons.add_a_photo_outlined),
                  label: Text(l10n.addPhoto),
                  onPressed: _sending ? null : _addPhoto,
                ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: WgdSpacing.md),
            WgdStatusMessage.error(_error!),
          ],
          const SizedBox(height: WgdSpacing.lg),
          WgdPrimaryButton(
            label: l10n.send,
            busy: _sending,
            busyLabel: l10n.sending,
            onPressed: _send,
          ),
        ],
      ),
    );
  }
}

typedef TicketList = ({
  List<SupportTicket> items,
  String? next,
  bool loadingMore,
});

class TicketsController extends AsyncNotifier<TicketList> {
  @override
  Future<TicketList> build() async {
    final page = await ref.watch(accountRepositoryProvider).tickets();
    return (items: page.items, next: page.next, loadingMore: false);
  }

  Future<void> loadMore() async {
    final current = state.value;
    if (current == null || current.next == null || current.loadingMore) return;
    state = AsyncData((
      items: current.items,
      next: current.next,
      loadingMore: true,
    ));
    try {
      final page = await ref
          .read(accountRepositoryProvider)
          .tickets(cursor: current.next);
      state = AsyncData((
        items: [...current.items, ...page.items],
        next: page.next,
        loadingMore: false,
      ));
    } on ApiException {
      state = AsyncData(current);
    }
  }
}

final ticketsProvider =
    AsyncNotifierProvider.autoDispose<TicketsController, TicketList>(
      TicketsController.new,
    );

class TicketsScreen extends ConsumerWidget {
  const TicketsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final tickets = ref.watch(ticketsProvider);
    final loc = MaterialLocalizations.of(context);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.myTickets)),
      body: tickets.when(
        loading: () => WgdStateView.loading(label: l10n.loading),
        error: (_, _) => WgdStateView.error(
          title: l10n.loadFailed,
          retryLabel: l10n.retry,
          onRetry: () => ref.invalidate(ticketsProvider),
        ),
        data: (data) => data.items.isEmpty
            ? WgdStateView.empty(
                icon: Icons.confirmation_number_outlined,
                title: l10n.noTickets,
                actionLabel: l10n.reportProblem,
                onAction: () => context.push(SupportRoutes.report()),
              )
            : ListView(
                children: [
                  for (final t in data.items)
                    ListTile(
                      title: Text(categoryLabel(l10n, t.category)),
                      subtitle: Text(
                        [
                          ?t.orderCode,
                          loc.formatMediumDate(t.createdAt),
                          t.message,
                        ].join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Text(ticketStatusLabel(l10n, t.status)),
                      onTap: () => context.push(SupportRoutes.ticket(t.id)),
                    ),
                  if (data.next != null)
                    Center(
                      child: data.loadingMore
                          ? const CircularProgressIndicator()
                          : TextButton(
                              onPressed: () =>
                                  ref.read(ticketsProvider.notifier).loadMore(),
                              child: Text(l10n.showMore),
                            ),
                    ),
                ],
              ),
      ),
    );
  }
}

final ticketProvider = FutureProvider.autoDispose.family<SupportTicket, String>(
  (ref, id) => ref.watch(accountRepositoryProvider).ticket(id),
);

class TicketScreen extends ConsumerWidget {
  const TicketScreen({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final ticket = ref.watch(ticketProvider(id));
    final theme = Theme.of(context);
    final loc = MaterialLocalizations.of(context);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.ticketTitle)),
      body: ticket.when(
        loading: () => WgdStateView.loading(label: l10n.loading),
        error: (_, _) => WgdStateView.error(
          title: l10n.loadFailed,
          retryLabel: l10n.retry,
          onRetry: () => ref.invalidate(ticketProvider(id)),
        ),
        data: (t) => ListView(
          padding: const EdgeInsets.all(WgdSpacing.md),
          children: [
            Text(
              ticketStatusLabel(l10n, t.status),
              style: theme.textTheme.headlineSmall,
            ),
            Text(
              [
                categoryLabel(l10n, t.category),
                ?t.orderCode,
                loc.formatMediumDate(t.createdAt),
              ].join(' · '),
            ),
            const SizedBox(height: WgdSpacing.md),
            Text(t.message),
            if (t.photos.isNotEmpty) ...[
              const SizedBox(height: WgdSpacing.md),
              Text(l10n.photoCount(t.photos.length)),
            ],
            if (t.resolution != null && t.resolution!.isNotEmpty) ...[
              const Divider(height: WgdSpacing.xl),
              Text(l10n.supportReply, style: theme.textTheme.titleSmall),
              const SizedBox(height: WgdSpacing.xs),
              Text(t.resolution!),
            ],
            if (t.orderCode != null) ...[
              const SizedBox(height: WgdSpacing.lg),
              OutlinedButton(
                onPressed: () => context.push('/o/${t.orderCode}'),
                child: Text(l10n.viewOrder),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
