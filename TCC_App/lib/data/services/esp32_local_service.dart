import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:multicast_dns/multicast_dns.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Cliente HTTP do ESP32 na rede local.
///
/// Durante o provisionamento o telefone deve estar conectado ao Access Point
/// do ESP32, normalmente em http://192.168.4.1. Depois que o ESP32 entra na
/// rede residencial, o endereco dele precisa ser descoberto/configurado para
/// continuar recebendo comandos pela rede local.
class Esp32LocalService {
  Esp32LocalService({Dio? client}) : _client = client ?? Dio();

  final Dio _client;
  static const _nativeChannel = MethodChannel('irrigacao_inteligente/network');

  Future<void> openWifiSettings() async {
    await _nativeChannel.invokeMethod<void>('openWifiSettings');
  }

  /// Faz o processo Android usar a rede Wi-Fi ativa, mesmo quando os dados
  /// moveis continuam ligados. Isso e necessario para acessar o AP do ESP32,
  /// que normalmente nao oferece internet.
  Future<bool> bindToWifiNetwork() async {
    try {
      return await _nativeChannel.invokeMethod<bool>('bindToWifi') ?? false;
    } on PlatformException {
      return false;
    }
  }

  /// Descobre o ESP32 que anuncia o servico HTTP via mDNS.
  /// Retorna uma URL como http://192.168.1.42:80 ou null quando nao encontra.
  Future<String?> discoverByMdns({
    Duration timeout = const Duration(seconds: 4),
  }) async {
    // O Android nao suporta reusePort no socket Dart. A biblioteca solicita
    // true por padrao, o que gera erros no Logcat e pode impedir o mDNS.
    final client = MDnsClient(
      rawDatagramSocketFactory:
          (
            host,
            port, {
            bool reuseAddress = true,
            bool reusePort = true,
            int ttl = 1,
          }) => RawDatagramSocket.bind(
            host,
            port,
            reuseAddress: reuseAddress,
            reusePort: false,
            ttl: ttl,
          ),
    );
    try {
      await client.start();
      final deadline = DateTime.now().add(timeout);
      await for (final ptr
          in client
              .lookup<PtrResourceRecord>(
                ResourceRecordQuery.serverPointer('_http._tcp.local'),
              )
              .timeout(timeout)) {
        if (!ptr.domainName.toLowerCase().contains('irrigacao-esp32')) continue;
        await for (final service
            in client
                .lookup<SrvResourceRecord>(
                  ResourceRecordQuery.service(ptr.domainName),
                )
                .timeout(timeout)) {
          await for (final address in client.lookup<IPAddressResourceRecord>(
            ResourceRecordQuery.addressIPv4(service.target),
          )) {
            return 'http://${address.address.address}:${service.port}';
          }
        }
        if (DateTime.now().isAfter(deadline)) break;
      }
    } finally {
      client.stop();
    }
    return null;
  }

  Future<bool> isReachable({String baseUrl = 'http://192.168.4.1'}) async {
    try {
      await _client.get<Map<String, dynamic>>(
        '$baseUrl/api/telemetry',
        options: Options(
          connectTimeout: const Duration(seconds: 3),
          receiveTimeout: const Duration(seconds: 3),
        ),
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<List<Esp32WifiNetwork>> scanNetworks({
    String baseUrl = 'http://192.168.4.1',
  }) async {
    final response = await _client.get<Map<String, dynamic>>(
      '$baseUrl/networks',
      options: Options(
        connectTimeout: const Duration(seconds: 5),
        receiveTimeout: const Duration(seconds: 5),
      ),
    );
    final data = response.data?['redes'];
    if (data is! List) return const [];
    return [
      for (final item in data.whereType<Map>())
        Esp32WifiNetwork(
          ssid: item['ssid']?.toString() ?? '',
          signal: (item['sinal'] as num?)?.toInt() ?? 0,
          secured: item['segura'] == true,
        ),
    ];
  }

  Future<void> configureNetwork({
    String baseUrl = 'http://192.168.4.1',
    required String ssid,
    required String password,
    String deviceToken = '',
    String plantId = '',
  }) async {
    await _client.post<void>(
      '$baseUrl/config',
      data: {
        'ssid': ssid,
        'senha': password,
        'device_token': deviceToken,
        'plant_id': plantId,
      },
      options: Options(
        connectTimeout: const Duration(seconds: 5),
        receiveTimeout: const Duration(seconds: 5),
      ),
    );
  }

  Future<void> configureDeviceToken({
    required String baseUrl,
    required String deviceToken,
    required String plantId,
  }) async {
    await _client.post<void>(
      '$baseUrl/api/device-token',
      data: {'device_token': deviceToken, 'plant_id': plantId},
      options: Options(
        connectTimeout: const Duration(seconds: 5),
        receiveTimeout: const Duration(seconds: 5),
      ),
    );
  }

  Future<String> provisionDevice({
    required SupabaseClient client,
    required String deviceId,
    required String plantId,
  }) async {
    String? accessToken = client.auth.currentSession?.accessToken;
    try {
      final refreshed = await client.auth.refreshSession();
      accessToken = refreshed.session?.accessToken ?? accessToken;
    } catch (_) {
      // A sessão atual ainda pode ser válida mesmo se a renovação falhar.
    }
    if (accessToken == null || accessToken.isEmpty) {
      throw StateError('Sessão do Supabase ausente ou expirada.');
    }
    final result = await client.functions.invoke(
      'esp32-provision',
      headers: {'Authorization': 'Bearer $accessToken'},
      body: {'device_id': deviceId, 'plant_id': plantId},
    );
    final data = result.data;
    final token = data is Map ? data['device_token']?.toString() : null;
    if (token == null || token.isEmpty) {
      throw StateError('O backend nao retornou o token do ESP32.');
    }
    return token;
  }

  Future<Map<String, dynamic>> telemetry({required String baseUrl}) async {
    final response = await _client.get<Map<String, dynamic>>(
      '$baseUrl/api/telemetry',
      options: Options(
        connectTimeout: const Duration(seconds: 3),
        receiveTimeout: const Duration(seconds: 12),
      ),
    );
    return response.data ?? const {};
  }

  /// Lê um lote da fila persistente do ESP32.
  ///
  /// O corpo de cada item permanece serializado para que o app/backend possa
  /// validar e persistir o evento ou a telemetria antes de confirmar a fila.
  Future<List<Esp32OfflineQueueItem>> offlineQueue({
    required String baseUrl,
    int limit = 20,
  }) async {
    final response = await _client.get<Map<String, dynamic>>(
      '$baseUrl/api/offline-queue',
      queryParameters: {'limite': limit},
      options: Options(
        connectTimeout: const Duration(seconds: 5),
        receiveTimeout: const Duration(seconds: 12),
      ),
    );
    final items = response.data?['itens'];
    if (items is! List) return const [];
    return [
      for (final item in items.whereType<Map>())
        Esp32OfflineQueueItem(
          type: item['tipo']?.toString() ?? '',
          id: item['id']?.toString() ?? '',
          body: item['corpo']?.toString() ?? '',
        ),
    ];
  }

  /// Remove da fila somente os itens já processados pelo app/backend.
  Future<int> acknowledgeOfflineQueue({
    required String baseUrl,
    required List<String> ids,
  }) async {
    if (ids.isEmpty) return 0;
    final response = await _client.post<Map<String, dynamic>>(
      '$baseUrl/api/offline-queue/ack',
      data: {'ids': ids},
      options: Options(
        connectTimeout: const Duration(seconds: 5),
        receiveTimeout: const Duration(seconds: 12),
      ),
    );
    return (response.data?['confirmados'] as num?)?.toInt() ?? 0;
  }

  Future<void> replayOfflineQueue({
    required String backendUrl,
    required String accessToken,
    required String plantId,
    required List<Esp32OfflineQueueItem> items,
  }) async {
    await _client.post<void>(
      '$backendUrl/functions/v1/esp32-ingest/replay',
      data: {
        'plant_id': plantId,
        'items': [
          for (final item in items)
            {'type': item.type, 'id': item.id, 'body': item.body},
        ],
      },
      options: Options(
        headers: {
          'Authorization': 'Bearer $accessToken',
          'Content-Type': 'application/json',
        },
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 30),
      ),
    );
  }

  Future<void> sendCommand({
    required String baseUrl,
    required String action,
    int valve = 1,
    int durationSeconds = 30,
  }) async {
    await _client.post<void>(
      '$baseUrl/api/command',
      data: {
        'acao': action,
        'valvula': valve,
        'duracao_segundos': durationSeconds,
      },
    );
  }

  Future<void> sendConfiguration({
    required String baseUrl,
    required Map<String, dynamic> configuration,
  }) async {
    await _client.post<void>('$baseUrl/api/config', data: configuration);
  }

  Future<void> reset({required String baseUrl}) async {
    await _client.post<void>('$baseUrl/api/reset');
  }
}

class Esp32WifiNetwork {
  const Esp32WifiNetwork({
    required this.ssid,
    required this.signal,
    required this.secured,
  });

  final String ssid;
  final int signal;
  final bool secured;
}

class Esp32OfflineQueueItem {
  const Esp32OfflineQueueItem({
    required this.type,
    required this.id,
    required this.body,
  });

  final String type;
  final String id;
  final String body;
}
