import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';

import '../catalogue/models.dart';

Map<String, Object?> _map(Object? v) =>
    v is Map ? Map<String, Object?>.from(v) : const <String, Object?>{};

List<Map<String, Object?>> _list(Object? v) => v is List
    ? v
          .whereType<Map<Object?, Object?>>()
          .map((e) => Map<String, Object?>.from(e))
          .toList()
    : const [];

DateTime _date(Object? v) =>
    (v is String ? DateTime.tryParse(v)?.toLocal() : null) ?? DateTime.now();

String _query(Map<String, String?> params) {
  final parts = [
    for (final e in params.entries)
      if (e.value != null) '${e.key}=${Uri.encodeQueryComponent(e.value!)}',
  ];
  return parts.isEmpty ? '' : '?${parts.join('&')}';
}

/// The signed-in customer's own account (`GET /auth/me`), with the fields the profile
/// screens need beyond the session's [AuthUser].
class Account {
  const Account({
    required this.name,
    required this.email,
    required this.phone,
    this.pendingEmail,
    this.hasPassword = false,
    this.avatarUrl,
    this.phoneConfirmationRequired = false,
    this.referralCode,
    this.kycTier = 1,
  });

  factory Account.fromJson(Map<String, Object?> j) => Account(
    name: j['name']?.toString() ?? '',
    email: j['email']?.toString() ?? '',
    phone: j['phone']?.toString() ?? '',
    pendingEmail: j['pending_email'] as String?,
    hasPassword: j['has_password'] == true,
    avatarUrl: j['avatar_url'] as String?,
    phoneConfirmationRequired: j['phone_confirmation_required'] == true,
    referralCode: j['referral_code'] as String?,
    kycTier: (j['kyc_tier'] as num?)?.toInt() ?? 1,
  );

  final String name;
  final String email;
  final String phone;
  final String? pendingEmail;
  final bool hasPassword;
  final String? avatarUrl;
  final bool phoneConfirmationRequired;
  final String? referralCode;
  final int kycTier;
}

class Wallet {
  const Wallet({
    required this.balance,
    required this.kycTier,
    required this.minTopUp,
    required this.dailyTopUp,
    required this.topUpAvailable,
    this.maxBalance,
  });

  factory Wallet.fromJson(Map<String, Object?> j) {
    final limits = _map(j['limits']);
    return Wallet(
      balance: Money.fromJson(j['balance']),
      kycTier: (j['kyc_tier'] as num?)?.toInt() ?? 1,
      minTopUp: Money.fromJson(limits['min_topup']),
      dailyTopUp: Money.fromJson(limits['daily_topup']),
      maxBalance: limits['max_balance'] == null
          ? null
          : Money.fromJson(limits['max_balance']),
      topUpAvailable: Money.fromJson(limits['topup_available']),
    );
  }

  final Money balance;
  final int kycTier;
  final Money minTopUp;
  final Money dailyTopUp;
  final Money? maxBalance;

  /// The most a top-up can be right now (today's allowance and room under the cap).
  final Money topUpAvailable;
}

class WalletEntry {
  const WalletEntry({
    required this.id,
    required this.credit,
    required this.amount,
    required this.label,
    required this.at,
    this.note,
  });

  factory WalletEntry.fromJson(Map<String, Object?> j) => WalletEntry(
    id: j['id']!.toString(),
    credit: j['direction'] == 'credit',
    amount: Money.fromJson(j['amount']),
    label: j['label']?.toString() ?? '',
    note: j['note'] as String?,
    at: _date(j['created_at']),
  );

  final String id;
  final bool credit;
  final Money amount;
  final String label;
  final String? note;
  final DateTime at;
}

class Referrals {
  const Referrals({
    required this.code,
    required this.shareUrl,
    required this.rewardPercent,
    required this.maxReward,
    required this.earned,
    this.people = const [],
  });

  factory Referrals.fromJson(Map<String, Object?> j) => Referrals(
    code: j['code']?.toString() ?? '',
    shareUrl: j['share_url']?.toString() ?? '',
    rewardPercent: (j['reward_percent'] as num?) ?? 0,
    maxReward: Money.fromJson(j['max_reward']),
    earned: Money.fromJson(j['earned']),
    people: [
      for (final r in _list(j['referrals']))
        (
          name: r['name'] as String?,
          status: r['status']?.toString() ?? '',
          reward: Money.fromJson(r['reward']),
          joinedAt: _date(r['joined_at']),
        ),
    ],
  );

  final String code;
  final String shareUrl;
  final num rewardPercent;
  final Money maxReward;
  final Money earned;
  final List<({String? name, String status, Money reward, DateTime joinedAt})>
  people;
}

class InboxItem {
  const InboxItem({
    required this.id,
    required this.title,
    required this.body,
    required this.read,
    required this.at,
    this.data = const {},
  });

  factory InboxItem.fromJson(Map<String, Object?> j) => InboxItem(
    id: j['id']!.toString(),
    title: j['title']?.toString() ?? '',
    body: j['body']?.toString() ?? '',
    read: j['read'] == true,
    at: _date(j['created_at']),
    data: _map(j['data']),
  );

  final String id;
  final String title;
  final String body;
  final bool read;
  final DateTime at;
  final Map<String, Object?> data;

  InboxItem markedRead() => InboxItem(
    id: id,
    title: title,
    body: body,
    read: true,
    at: at,
    data: data,
  );

  /// The in-app page this notification is about, if any.
  String? get link => notificationLink(data);
}

/// The in-app page a notification's `data` points at (inbox items and tapped pushes alike).
String? notificationLink(Map<String, Object?> data) => switch (data) {
  {'order': final String code} when code.isNotEmpty => '/o/$code',
  {'ticket': final String id} when id.isNotEmpty => '/support/tickets/$id',
  {'conversation': final String id} when id.isNotEmpty => '/chats/$id',
  _ => null,
};

class SupportTicket {
  const SupportTicket({
    required this.id,
    required this.category,
    required this.message,
    required this.status,
    required this.createdAt,
    this.orderCode,
    this.resolution,
    this.photos = const [],
  });

  factory SupportTicket.fromJson(Map<String, Object?> j) => SupportTicket(
    id: j['id']!.toString(),
    category: j['category']?.toString() ?? 'other',
    message: j['message']?.toString() ?? '',
    status: j['status']?.toString() ?? 'open',
    orderCode: j['order_code'] as String?,
    resolution: j['resolution'] as String?,
    photos: (j['photos'] as List? ?? const []).whereType<String>().toList(),
    createdAt: _date(j['created_at']),
  );

  final String id;
  final String category;
  final String message;
  final String status;
  final String? orderCode;
  final String? resolution;
  final List<String> photos;
  final DateTime createdAt;
}

/// A wallet top-up started at a gateway (`POST /me/wallet/topups`).
class TopUpPayment {
  const TopUpPayment({
    required this.reference,
    required this.status,
    this.checkoutUrl,
  });

  factory TopUpPayment.fromJson(Map<String, Object?> j) => TopUpPayment(
    reference: j['reference']!.toString(),
    status: j['status']?.toString() ?? 'initiated',
    checkoutUrl: j['checkout_url'] as String?,
  );

  final String reference;
  final String status;
  final String? checkoutUrl;

  bool get succeeded => status == 'succeeded';
  bool get failed => status == 'failed' || status == 'abandoned';
}

/// Everything the Wallet and Profile tabs talk to the server about.
class AccountRepository {
  AccountRepository(this._client);

  final ApiClient _client;

  Future<Account> me() async =>
      Account.fromJson(await _client.getJson('/auth/me'));

  /// Saves name and phone; a new phone needs [currentPassword] when the account has one.
  Future<Map<String, Object?>> updateProfile({
    String? name,
    String? phone,
    String? avatarPath,
    bool removeAvatar = false,
    String? currentPassword,
  }) async => _asMap(
    await _client.send(
      'PATCH',
      '/auth/me',
      body: {
        'name': ?name,
        'phone': ?phone,
        if (avatarPath != null || removeAvatar) 'avatar_path': avatarPath,
        'current_password': ?currentPassword,
      },
    ),
  );

  Future<Map<String, Object?>> confirmPhone(String phone) =>
      _client.postJson('/auth/phone/confirm', {'phone': phone});

  Future<void> setPassword({
    String? currentPassword,
    required String password,
  }) async {
    await _client.postJson('/auth/password', {
      'current_password': ?currentPassword,
      'password': password,
      'password_confirmation': password,
    });
  }

  Future<void> requestEmailChange(String email) async {
    await _client.postJson('/auth/email/change', {'email': email});
  }

  Future<Map<String, Object?>> confirmEmailChange(String code) =>
      _client.postJson('/auth/email/confirm', {'code': code});

  /// Sends a code to the account's email. Throws `account_delete_blocked` (with
  /// `meta.reasons`) when the account cannot be deleted yet.
  Future<void> requestDeletion() async {
    await _client.postJson('/auth/account/delete-code', const {});
  }

  Future<void> deleteAccount({required String code, String? reason}) async {
    await _client.send(
      'DELETE',
      '/auth/account',
      body: {'code': code, 'reason': ?reason},
    );
  }

  Future<Wallet> wallet() async =>
      Wallet.fromJson(await _client.getJson('/me/wallet'));

  /// [direction] is `credit` (money in) or `debit` (money out); null for both.
  Future<Page<WalletEntry>> walletHistory({
    String? direction,
    String? cursor,
  }) async {
    final body = await _client.getEnvelope(
      '/me/wallet/transactions${_query({'direction': direction, 'cursor': cursor})}',
    );
    return Page(
      _list(body['data']).map(WalletEntry.fromJson).toList(),
      next: _map(body['meta'])['next_cursor'] as String?,
    );
  }

  /// Starts a top-up. The same [idempotencyKey] on a retry returns the first payment.
  Future<TopUpPayment> topUp({
    required int amountKobo,
    required String gateway,
    required String idempotencyKey,
  }) async => TopUpPayment.fromJson(
    await _client.postJson(
      '/me/wallet/topups',
      {'amount_kobo': amountKobo, 'gateway': gateway},
      headers: {'Idempotency-Key': idempotencyKey},
    ),
  );

  Future<TopUpPayment> verifyTopUp(String reference) async =>
      TopUpPayment.fromJson(
        await _client.postJson('/me/payments/$reference/verify', const {}),
      );

  Future<Referrals> referrals() async =>
      Referrals.fromJson(await _client.getJson('/me/referrals'));

  Future<({List<InboxItem> items, String? next, int unread})> inbox({
    String? cursor,
  }) async {
    final body = await _client.getEnvelope(
      '/me/notifications${_query({'cursor': cursor})}',
    );
    final meta = _map(body['meta']);
    return (
      items: _list(body['data']).map(InboxItem.fromJson).toList(),
      next: meta['next_cursor'] as String?,
      unread: (meta['unread'] as num?)?.toInt() ?? 0,
    );
  }

  /// Marks [ids] read, or everything when null.
  Future<void> markRead([List<String>? ids]) async {
    await _client.postJson('/me/notifications/read', {'ids': ?ids});
  }

  Future<Page<SupportTicket>> tickets({String? cursor}) async {
    final body = await _client.getEnvelope(
      '/me/support-tickets${_query({'cursor': cursor})}',
    );
    return Page(
      _list(body['data']).map(SupportTicket.fromJson).toList(),
      next: _map(body['meta'])['next_cursor'] as String?,
    );
  }

  Future<SupportTicket> ticket(String id) async =>
      SupportTicket.fromJson(await _client.getJson('/me/support-tickets/$id'));

  Future<SupportTicket> openTicket({
    required String category,
    required String message,
    String? orderCode,
    List<String> photoPaths = const [],
  }) async => SupportTicket.fromJson(
    await _client.postJson('/me/support-tickets', {
      'category': category,
      'message': message,
      'order_code': ?orderCode,
      if (photoPaths.isNotEmpty) 'photo_paths': photoPaths,
    }),
  );

  /// Asks for a signed upload URL for one file (`POST /uploads`).
  Future<({String path, String url})> uploadSlot(
    String kind,
    String contentType,
  ) async {
    final j = await _client.postJson('/uploads', {
      'kind': kind,
      'content_type': contentType,
    });
    return (path: j['path']!.toString(), url: j['upload_url']!.toString());
  }

  static Map<String, Object?> _asMap(Object? data) => data is Map
      ? Map<String, Object?>.from(data)
      : throw const ApiException(ApiError.unknown);
}

final accountRepositoryProvider = Provider<AccountRepository>(
  (ref) => AccountRepository(ref.watch(apiClientProvider)),
);

/// A photo the customer picked: its bytes and type, ready to upload.
typedef PickedPhoto = ({Uint8List bytes, String contentType, String name});

/// Opens the photo library (or camera); null when the customer backs out. Tests swap it.
final photoPickerProvider =
    Provider<Future<PickedPhoto?> Function({bool camera})>(
      (ref) => ({bool camera = false}) async {
        final file = await ImagePicker().pickImage(
          source: camera ? ImageSource.camera : ImageSource.gallery,
          maxWidth: 1600,
          maxHeight: 1600,
          imageQuality: 85,
        );
        if (file == null) return null;
        final name = file.name.toLowerCase();
        final type = name.endsWith('.png')
            ? 'image/png'
            : name.endsWith('.webp')
            ? 'image/webp'
            : 'image/jpeg';
        return (
          bytes: await file.readAsBytes(),
          contentType: type,
          name: file.name,
        );
      },
    );

/// Sends a picked photo to private storage and returns its path for the API. The signed URL
/// carries its own permission, so this does not go through the API client.
final photoUploaderProvider =
    Provider<Future<String> Function(String kind, PickedPhoto photo)>((ref) {
      return (kind, photo) async {
        final slot = await ref
            .read(accountRepositoryProvider)
            .uploadSlot(kind, photo.contentType);
        try {
          await Dio().put<void>(
            slot.url,
            data: Stream.fromIterable([photo.bytes]),
            options: Options(
              headers: {
                Headers.contentTypeHeader: photo.contentType,
                Headers.contentLengthHeader: photo.bytes.length,
              },
            ),
          );
        } on DioException {
          throw const ApiException(
            ApiError(
              code: 'upload_failed',
              message: 'The photo could not be sent.',
            ),
          );
        }
        return slot.path;
      };
    });
