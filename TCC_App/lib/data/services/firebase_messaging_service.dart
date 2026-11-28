import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../firebase_options.dart';
import 'local_notification_service.dart';

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
}

class FirebaseMessagingService {
  FirebaseMessagingService._();

  static final _messaging = FirebaseMessaging.instance;
  static bool _initialized = false;

  static Future<void> initialize(SupabaseClient client) async {
    if (_initialized) return;

    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);

    await _messaging.requestPermission(alert: true, badge: true, sound: true);

    FirebaseMessaging.onMessage.listen((message) {
      final notification = message.notification;
      if (notification == null) return;
      LocalNotificationService.show(
        id:
            message.messageId?.hashCode ??
            DateTime.now().millisecondsSinceEpoch,
        title: notification.title ?? 'Irrigacao Inteligente',
        body: notification.body ?? '',
      );
    });

    // O token FCM e o identificador usado pelo envio HTTP v1.
    // ignore: deprecated_member_use
    _messaging.onTokenRefresh.listen((token) async {
      try {
        await _saveToken(client, token);
      } catch (error, stackTrace) {
        debugPrint('Falha ao atualizar token FCM: $error');
        debugPrintStack(stackTrace: stackTrace);
      }
    });
    client.auth.onAuthStateChange.listen((_) async {
      try {
        await _registerCurrentToken(client);
      } catch (error, stackTrace) {
        debugPrint('Falha ao registrar token FCM apos autenticacao: $error');
        debugPrintStack(stackTrace: stackTrace);
      }
    });
    await _tryRegisterCurrentToken(client);
    _initialized = true;
  }

  static Future<void> _tryRegisterCurrentToken(SupabaseClient client) async {
    try {
      await _registerCurrentToken(client);
    } catch (error, stackTrace) {
      debugPrint('Falha ao registrar token FCM: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  static Future<void> _registerCurrentToken(SupabaseClient client) async {
    // ignore: deprecated_member_use
    final token = await _messaging.getToken();
    if (token == null || token.isEmpty) return;
    await _saveToken(client, token);
  }

  static Future<void> _saveToken(SupabaseClient client, String token) async {
    final user = client.auth.currentUser;
    if (user == null) return;

    final platform = defaultTargetPlatform == TargetPlatform.iOS
        ? 'ios'
        : defaultTargetPlatform == TargetPlatform.android
        ? 'android'
        : 'web';
    await client.from('notification_devices').upsert({
      'user_id': user.id,
      'fcm_token': token,
      'platform': platform,
      'app_id': DefaultFirebaseOptions.currentPlatform.appId,
      'active': true,
      'last_seen_at': DateTime.now().toUtc().toIso8601String(),
    }, onConflict: 'fcm_token');
  }
}
