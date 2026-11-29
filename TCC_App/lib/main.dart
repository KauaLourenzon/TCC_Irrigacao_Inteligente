import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app/app.dart';
import 'core/config/environment.dart';
import 'data/services/local_notification_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await LocalNotificationService.initialize();
  } catch (error, stackTrace) {
    // Uma falha nas notificações não pode impedir o restante do aplicativo de
    // abrir. O serviço tenta inicializar novamente quando for utilizado.
    debugPrint('Falha ao inicializar notificações: $error');
    debugPrintStack(stackTrace: stackTrace);
  }

  if (Environment.isSupabaseConfigured) {
    await Supabase.initialize(
      url: Environment.supabaseUrl,
      publishableKey: Environment.supabasePublishableKey,
    );
  }

  runApp(const IrrigacaoInteligenteApp());
}
