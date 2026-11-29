import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:multicast_dns/multicast_dns.dart';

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
      await for (final ptr in client.lookup<PtrResourceRecord>(
        ResourceRecordQuery.serverPointer('_http._tcp.local'),
      )) {
        if (!ptr.domainName.toLowerCase().contains('irrigacao-esp32')) continue;
        await for (final service in client.lookup<SrvResourceRecord>(
          ResourceRecordQuery.service(ptr.domainName),
        )) {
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
        receiveTimeout: const Duration(seconds: 15),
      ),
    );
    final data = response.data?['redes'];
    if (data == null) return const [];
    return [
      for (final item in data.whereType<Map>())
        Esp32WifiNetwork(
          ssid: item['ssid']?.toString() ?? '',
          signal: (item['sinal'] as num?)?.toInt() ?? 0,
          secured: item['segura'] == true,
        ),
    ];
  }

  Future<bool> configureNetwork({
    String baseUrl = 'http://192.168.4.1',
    required String ssid,
    required String password,
    String deviceToken = '',
    String plantId = '',
  }) async {
    final response = await _client.post<Map<String, dynamic>>(
      '$baseUrl/config',
      data: {
        'ssid': ssid,
        'senha': password,
        'device_token': deviceToken,
        'plant_id': plantId,
      },
      options: Options(
        connectTimeout: const Duration(seconds: 5),
        receiveTimeout: const Duration(seconds: 20),
      ),
    );
    return response.data?['wifi_conectado'] == true;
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

  /// Aguarda o ESP32 reiniciar, conectar ao Wi-Fi, sincronizar o relogio e
  /// terminar a inicializacao do firmware.
  ///
  /// O endereco pode mudar depois que o ESP32 sai do Access Point e entra na
  /// rede residencial; por isso a descoberta mDNS e tentada durante a espera.
  Future<String?> waitUntilReady({
    String initialBaseUrl = 'http://192.168.4.1',
    Duration timeout = const Duration(seconds: 60),
  }) async {
    var candidate = initialBaseUrl;
    var attempt = 0;
    final deadline = DateTime.now().add(timeout);

    while (DateTime.now().isBefore(deadline)) {
      try {
        final payload = await telemetry(baseUrl: candidate);
        final ready =
            payload['wifi_conectado'] == true &&
            payload['ntp_sincronizado'] == true &&
            payload['firmware_pronto'] == true;
        if (ready) return candidate;
      } catch (_) {
        // Durante o reinicio o ESP32 fica temporariamente indisponivel.
      }

      attempt++;
      if (attempt.isEven) {
        // Reavalia a rede ativa depois que o Access Point do ESP32 cai.
        await bindToWifiNetwork();
        final discovered = await discoverByMdns(
          timeout: const Duration(seconds: 2),
        );
        if (discovered != null) candidate = discovered;
      }
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    return null;
  }

  /// Lê um lote da fila persistente mantida pelo ESP32.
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

  /// Remove da fila somente os itens que o app já processou.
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
