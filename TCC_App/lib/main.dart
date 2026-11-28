import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app/app.dart';
import 'core/config/environment.dart';
import 'data/services/firebase_messaging_service.dart';
import 'data/services/local_notification_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await LocalNotificationService.initialize();

  if (!Environment.isSupabaseConfigured) {
    throw StateError(
      'Supabase obrigatorio: informe SUPABASE_PUBLISHABLE_KEY ao executar o app.',
    );
  }
  await Supabase.initialize(
    url: Environment.supabaseUrl,
    publishableKey: Environment.supabasePublishableKey,
  );
  await FirebaseMessagingService.initialize(Supabase.instance.client);

  runApp(const IrrigacaoInteligenteApp());
}
