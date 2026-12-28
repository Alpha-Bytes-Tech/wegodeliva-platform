import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';
import 'package:wegodeliva_ui/wegodeliva_ui.dart';

import '../account/inbox_screen.dart';
import '../chat/chat_repository.dart';
import '../chat/chat_screen.dart';
import '../account/profile_screens.dart';
import '../account/support_screens.dart';
import '../l10n/generated/app_localizations.dart';
import '../settings/theme_mode.dart';

/// Profile (spec 09 §9.7): account, notifications, referrals, favourites, addresses, help,
/// appearance, legal pages, password, sign out and delete account.
class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final auth = ref.watch(authControllerProvider);
    final user = auth is SignedIn ? auth.user : null;
    final settings = ref.watch(appSettingsProvider).value;
    final mode = ref.watch(themeModeProvider);
    final installed = ref.watch(appConfigProvider).appVersion;
    final account = ref.watch(accountProvider).value;
    final unread = ref.watch(inboxProvider).value?.unread ?? 0;
    final unreadChats =
        ref.watch(chatsProvider).value?.fold<int>(0, (n, c) => n + c.unread) ??
        0;
    final referrals = settings?.features['referrals'] ?? false;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.tabProfile)),
      body: ListView(
        children: [
          if (user != null)
            ListTile(
              leading: account == null
                  ? CircleAvatar(
                      child: Text(
                        user.name.isEmpty ? '?' : user.name[0].toUpperCase(),
                      ),
                    )
                  : AccountAvatar(account: account),
              title: Text(user.name),
              subtitle: Text(user.email),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push(AccountRoutes.edit),
            ),
          if (account?.phoneConfirmationRequired ?? false)
            Card(
              margin: const EdgeInsets.symmetric(
                horizontal: WgdSpacing.md,
                vertical: WgdSpacing.xs,
              ),
              child: ListTile(
                leading: const Icon(Icons.phone_android),
                title: Text(l10n.confirmPhoneTitle),
                subtitle: Text(l10n.confirmPhoneShort),
                onTap: () => showDialog<bool>(
                  context: context,
                  builder: (_) => const ConfirmPhoneDialog(),
                ),
              ),
            ),
          ListTile(
            leading: Badge(
              isLabelVisible: unreadChats > 0,
              label: Text('$unreadChats'),
              child: const Icon(Icons.chat_bubble_outline),
            ),
            title: Text(l10n.messages),
            subtitle: unreadChats > 0
                ? Text(l10n.unreadCount(unreadChats))
                : null,
            onTap: () => context.push(ChatRoutes.list),
          ),
          ListTile(
            leading: Badge(
              isLabelVisible: unread > 0,
              label: Text('$unread'),
              child: const Icon(Icons.notifications_none),
            ),
            title: Text(l10n.inboxTitle),
            subtitle: unread > 0 ? Text(l10n.unreadCount(unread)) : null,
            onTap: () => context.push(AccountRoutes.inbox),
          ),
          if (referrals)
            ListTile(
              leading: const Icon(Icons.card_giftcard),
              title: Text(l10n.referTitle),
              onTap: () => context.push(AccountRoutes.referrals),
            ),
          ListTile(
            leading: const Icon(Icons.favorite_border),
            title: Text(l10n.favouritesTitle),
            onTap: () => context.push('/favourites'),
          ),
          ListTile(
            leading: const Icon(Icons.place_outlined),
            title: Text(l10n.addressesTitle),
            onTap: () => context.push('/addresses'),
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              WgdSpacing.md,
              WgdSpacing.sm,
              WgdSpacing.md,
              0,
            ),
            child: Text(
              l10n.appearance,
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(WgdSpacing.md),
            child: SegmentedButton<ThemeMode>(
              segments: [
                ButtonSegment(
                  value: ThemeMode.system,
                  label: Text(l10n.themeSystem),
                ),
                ButtonSegment(
                  value: ThemeMode.light,
                  label: Text(l10n.themeLight),
                ),
                ButtonSegment(
                  value: ThemeMode.dark,
                  label: Text(l10n.themeDark),
                ),
              ],
              selected: {mode},
              onSelectionChanged: (s) =>
                  ref.read(themeModeProvider.notifier).set(s.first),
            ),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.support_agent),
            title: Text(l10n.supportTitle),
            onTap: () => context.push(SupportRoutes.home),
          ),
          for (final page in settings?.pages ?? const <PageLink>[])
            if (page.slug != 'faq')
              ListTile(
                leading: const Icon(Icons.description_outlined),
                title: Text(page.title),
                onTap: () => context.push('/pages/${page.slug}'),
              ),
          if (settings != null && settings.canUpdate(installed))
            ListTile(
              leading: const Icon(Icons.system_update),
              title: Text(l10n.updateAvailable),
            ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.lock_outline),
            title: Text(
              account?.hasPassword ?? true
                  ? l10n.changePassword
                  : l10n.setPassword,
            ),
            onTap: () => context.push(AccountRoutes.password),
          ),
          ListTile(
            leading: const Icon(Icons.logout),
            title: Text(l10n.signOut),
            onTap: () => ref.read(authControllerProvider.notifier).signOut(),
          ),
          ListTile(
            leading: Icon(
              Icons.delete_outline,
              color: Theme.of(context).colorScheme.error,
            ),
            title: Text(l10n.deleteAccount),
            onTap: () => context.push(AccountRoutes.delete),
          ),
          Padding(
            padding: const EdgeInsets.all(WgdSpacing.md),
            child: Text(
              l10n.versionLabel(installed),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}
