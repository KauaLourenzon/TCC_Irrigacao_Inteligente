import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../data/services/supabase_plant_store.dart';
import '../../data/services/ai_plant_service.dart';
import '../../data/services/supabase_history_store.dart';
import '../../data/services/supabase_notification_store.dart';
import '../../data/services/esp32_local_service.dart';
import '../../data/services/local_notification_service.dart';
import '../../domain/models/models.dart';

const _green = Color(0xFF00513E);
const _greenDark = Color(0xFF003F32);
const _mint = Color(0xFFE7F6EC);
const _background = Color(0xFFF7FAF5);
const _showWaterAlert = false;
const _valve2DisplayName = 'Inundação';

// ignore: library_private_types_in_public_api
void showNotificationDrawer(
  BuildContext context, {
  List<AppNotification>? notifications,
}) {
  showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Notificações',
    barrierColor: Colors.black54,
    transitionDuration: const Duration(milliseconds: 240),
    pageBuilder: (context, animation, secondaryAnimation) => Align(
      alignment: Alignment.centerRight,
      child: Material(
        color: Colors.transparent,
        child: _NotificationDrawer(
          initialNotifications: notifications ?? _globalNotifications,
          onClose: () => Navigator.pop(context),
        ),
      ),
    ),
    transitionBuilder: (context, animation, secondaryAnimation, child) =>
        SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(1, 0),
            end: Offset.zero,
          ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOut)),
          child: child,
        ),
  );
}

class AppNotification {
  AppNotification({
    required this.title,
    required this.message,
    required this.time,
    required this.icon,
    this.critical = false,
  });

  final String title;
  final String message;
  final String time;
  final IconData icon;
  final bool critical;
}

final _globalNotifications = <AppNotification>[];

class _NotificationDrawer extends StatefulWidget {
  const _NotificationDrawer({
    required this.initialNotifications,
    required this.onClose,
  });
  final List<AppNotification> initialNotifications;
  final VoidCallback onClose;

  @override
  State<_NotificationDrawer> createState() => _NotificationDrawerState();
}

class _NotificationDrawerState extends State<_NotificationDrawer> {
  late final notifications = widget.initialNotifications;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Container(
      width: MediaQuery.sizeOf(context).width * .86,
      height: double.infinity,
      color: _background,
      padding: const EdgeInsets.fromLTRB(18, 18, 12, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Notificações',
                  style: TextStyle(
                    color: _greenDark,
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (notifications.isNotEmpty)
                TextButton(
                  onPressed: () => setState(notifications.clear),
                  child: const Text('Apagar todas'),
                ),
              IconButton(
                onPressed: widget.onClose,
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          const Divider(),
          if (notifications.isEmpty)
            const Expanded(
              child: Center(
                child: Text(
                  'Nenhuma notificação',
                  style: TextStyle(color: Colors.black54),
                ),
              ),
            )
          else
            Expanded(
              child: ListView.separated(
                itemCount: notifications.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final notification = notifications[index];
                  return ListTile(
                    contentPadding: const EdgeInsets.symmetric(vertical: 8),
                    leading: CircleAvatar(
                      backgroundColor: notification.critical
                          ? Colors.red.withValues(alpha: .12)
                          : _mint,
                      child: Icon(
                        notification.icon,
                        color: notification.critical ? Colors.red : _green,
                      ),
                    ),
                    title: Text(
                      notification.title,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        '${notification.message}\n${notification.time}',
                      ),
                    ),
                    trailing: IconButton(
                      tooltip: 'Apagar notificação',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () =>
                          setState(() => notifications.removeAt(index)),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    ),
  );
}

class MockAppShell extends StatefulWidget {
  const MockAppShell({super.key});

  @override
  State<MockAppShell> createState() => _MockAppShellState();
}

class _MockAppShellState extends State<MockAppShell> {
  static const double _configuredVemlMaxLux = 3775;
  static const _notificationsStorageKey = 'app_notifications_v1';
  bool isLoading = true;
  bool isAddingPlant = false;
  bool isEditingPlant = false;
  int selectedIndex = 0;
  String plantName = '';
  String irrigationMode = 'Inteligente';
  String pendingScientificName = '';
  String? pendingImagePath;
  String valve2Mode = _valve2DisplayName;
  String pendingFrequency = '1';
  String pendingFinishMode = 'Duração';
  int pendingDurationSeconds = 30;
  double pendingSoilTrigger = 35;
  double pendingSoilHumidityTarget = 50;
  double pendingLightIdeal = 60;
  List<ScheduleTimeInput> pendingScheduleTimes = const [];
  final plantNames = <String>[];
  final plantModes = <String, String>{};
  final plantValve2Modes = <String, String>{};
  final plantFrequencies = <String, String>{};
  final plantScheduleTimes = <String, List<ScheduleTimeInput>>{};
  final plantModeConfigurations =
      <String, Map<String, PlantModeConfiguration>>{};
  final plantFinishModes = <String, String>{};
  final plantDurations = <String, int>{};
  final plantSoilTriggers = <String, double>{};
  final plantSoilTargets = <String, double>{};
  final plantLightIdeals = <String, double>{};
  final plantIds = <String, String>{};
  final plantManualAutomaticStop = <String, bool>{};
  final plantManualDurations = <String, double>{};
  final plantManualSafetyTimes = <String, double>{};
  SupabasePlantStore? plantStore;
  SupabaseHistoryStore? historyStore;
  SupabaseNotificationStore? notificationStore;
  final esp32Service = Esp32LocalService();
  Timer? esp32TelemetryTimer;
  SensorReading? latestEsp32Reading;
  bool esp32Online = false;
  bool esp32TelemetryRequestInProgress = false;
  int esp32ConsecutiveFailures = 0;
  DateTime? lastEsp32TelemetryAt;
  DateTime? lastEsp32DiscoveryAt;
  bool bmeSensorOk = true;
  bool vemlSensorOk = true;
  String? esp32BaseUrl;
  String esp32WifiName = '';
  int? activeValve;
  bool _hasSeenEsp32Online = false;
  final appNotifications = _globalNotifications;
  String? lastEsp32Event;
  int? lastEsp32EventId;
  bool _programmedIrrigationNotification = false;
  bool hasReceivedFirstTelemetry = false;
  bool offlineQueueProcessing = false;
  final processedOfflineQueueIds = <String>{};
  DateTime? lastReadingSavedAt;
  int? lastKnownValve;
  final liveReadings = <SensorReadingRecord>[];
  final liveEvents = <IrrigationEventRecord>[];
  final historyScrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    plantStore = SupabasePlantStore(Supabase.instance.client);
    historyStore = SupabaseHistoryStore(Supabase.instance.client);
    notificationStore = SupabaseNotificationStore(Supabase.instance.client);
    _loadPlants();
    _loadAppNotifications();
    _startEsp32TelemetryPolling();
  }

  Future<void> _loadAppNotifications() async {
    final preferences = await SharedPreferences.getInstance();
    final stored = preferences.getStringList(_notificationsStorageKey) ?? [];
    final loaded = <AppNotification>[];
    for (final item in stored) {
      final parts = item.split('|');
      if (parts.length < 4) continue;
      loaded.add(
        AppNotification(
          title: parts[0],
          message: parts[1],
          time: parts[2],
          icon: parts[3] == 'critical'
              ? Icons.warning_amber_rounded
              : Icons.notifications_outlined,
          critical: parts[3] == 'critical',
        ),
      );
    }
    if (!mounted) return;
    setState(() => appNotifications.addAll(loaded));
  }

  Future<void> _persistAppNotifications() async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setStringList(
      _notificationsStorageKey,
      appNotifications
          .take(30)
          .map(
            (item) =>
                '${item.title}|${item.message}|${item.time}|${item.critical ? 'critical' : 'normal'}',
          )
          .toList(),
    );
  }

  Future<void> _addAppNotification({
    required String title,
    required String message,
    required IconData icon,
    bool critical = false,
    int? systemId,
  }) async {
    final displayedTitle = _programmedIrrigationNotification
        ? 'Irrigação realizada'
        : title;
    _programmedIrrigationNotification = false;
    final item = AppNotification(
      title: displayedTitle,
      message: message,
      time: 'Agora',
      icon: icon,
      critical: critical,
    );
    if (mounted) {
      setState(() => appNotifications.insert(0, item));
    }
    await _persistAppNotifications();
    if (systemId != null) {
      await LocalNotificationService.show(
        id: systemId,
        title: displayedTitle,
        body: message,
      );
    }
  }

  void _startEsp32TelemetryPolling() {
    unawaited(_refreshEsp32Telemetry());
    esp32TelemetryTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => unawaited(_refreshEsp32Telemetry()),
    );
  }

  Future<String> _resolveEsp32BaseUrl() async {
    final now = DateTime.now();
    final shouldDiscover =
        esp32BaseUrl == null ||
        (esp32ConsecutiveFailures >= 3 &&
            (lastEsp32DiscoveryAt == null ||
                now.difference(lastEsp32DiscoveryAt!) >=
                    const Duration(seconds: 15)));
    if (shouldDiscover) {
      lastEsp32DiscoveryAt = now;
      await esp32Service.bindToWifiNetwork();
      final discovered = await esp32Service.discoverByMdns(
        timeout: const Duration(seconds: 2),
      );
      if (discovered != null) return discovered;
    }
    return esp32BaseUrl ?? 'http://192.168.4.1';
  }

  Future<void> _refreshEsp32Telemetry() async {
    if (esp32TelemetryRequestInProgress) return;
    esp32TelemetryRequestInProgress = true;
    try {
      final baseUrl = await _resolveEsp32BaseUrl();
      final payload = await esp32Service.telemetry(baseUrl: baseUrl);
      final sensors = payload['sensores'];
      if (sensors is! Map) throw const FormatException('Sensores ausentes');
      final bmeOk = sensors['bme280_ok'] is bool
          ? sensors['bme280_ok'] == true
          : true;
      final vemlOk = sensors['veml7700_ok'] is bool
          ? sensors['veml7700_ok'] == true
          : true;
      final reading = SensorReading(
        soilMoisture: _telemetryDouble(sensors['umidade_solo']),
        temperature: _telemetryDouble(sensors['temperatura']),
        airHumidity: _telemetryDouble(sensors['umidade_ar']),
        pressure: _telemetryDouble(sensors['pressao']),
        illuminance: _telemetryDouble(sensors['luminosidade']),
        lowWater: sensors['sem_agua'] == true,
        recordedAt: DateTime.now(),
      );
      final irrigationActive = payload['irrigacao_ativa'] == true;
      final reportedValve = (payload['valvula_ativa'] as num?)?.toInt();
      final event = payload['ultimo_evento']?.toString();
      final eventId = (payload['evento_id'] as num?)?.toInt();
      final eventStartedAt = (payload['ultimo_evento_inicio'] as num?)?.toInt();
      final eventDuration = (payload['ultimo_evento_duracao'] as num?)?.toInt();
      final eventValve = (payload['ultimo_evento_valvula'] as num?)?.toInt();
      if (irrigationActive && (reportedValve == 1 || reportedValve == 2)) {
        lastKnownValve = reportedValve;
      }
      if (!hasReceivedFirstTelemetry) {
        lastEsp32Event = event;
        lastEsp32EventId = eventId;
        hasReceivedFirstTelemetry = true;
      } else if (event != null &&
          (eventId != null
              ? eventId != lastEsp32EventId
              : event != lastEsp32Event)) {
        lastEsp32Event = event;
        lastEsp32EventId = eventId;
        await _handleEsp32Event(
          event,
          reportedMode: payload['modo']?.toString(),
          eventStartedAt: eventStartedAt,
          eventDuration: eventDuration,
          eventValve: eventValve,
        );
      }
      await _evaluateSensorNotifications(reading, bmeOk: bmeOk, vemlOk: vemlOk);
      await _persistEsp32Reading(
        reading,
        payload['device_id']?.toString() ?? '',
      );
      esp32ConsecutiveFailures = 0;
      lastEsp32TelemetryAt = DateTime.now();
      if (!mounted) return;
      setState(() {
        esp32BaseUrl = baseUrl;
        esp32WifiName = payload['wifi_ssid']?.toString() ?? esp32WifiName;
        latestEsp32Reading = reading;
        esp32Online = true;
        bmeSensorOk = bmeOk;
        vemlSensorOk = vemlOk;
        _hasSeenEsp32Online = true;
        activeValve =
            irrigationActive && (reportedValve == 1 || reportedValve == 2)
            ? reportedValve
            : null;
      });
      unawaited(_drainEsp32OfflineQueue(baseUrl));
    } catch (_) {
      esp32ConsecutiveFailures++;
      if (mounted) setState(() {});
      if (esp32ConsecutiveFailures < 3) return;
      if (!mounted) return;
      final wasOnline = esp32Online && _hasSeenEsp32Online;
      setState(() {
        esp32Online = false;
        bmeSensorOk = false;
        vemlSensorOk = false;
      });
      if (wasOnline) {
        await _addAppNotification(
          title: 'ESP32 desconectado',
          message: 'A conexão com o dispositivo foi perdida.',
          icon: Icons.wifi_off_rounded,
          critical: true,
        );
        await LocalNotificationService.show(
          id: 3201,
          title: 'ESP32 desconectado',
          body: 'A conexão com o dispositivo foi perdida.',
        );
      }
    } finally {
      esp32TelemetryRequestInProgress = false;
    }
  }

  Future<void> _persistEsp32Reading(
    SensorReading reading,
    String deviceId,
  ) async {
    final now = DateTime.now();
    if (lastReadingSavedAt != null &&
        now.difference(lastReadingSavedAt!) < const Duration(seconds: 30)) {
      return;
    }
    lastReadingSavedAt = now;
    final record = SensorReadingRecord(
      soilMoisture: reading.soilMoisture,
      temperature: reading.temperature,
      airHumidity: reading.airHumidity,
      illuminance: reading.illuminance,
      recordedAt: now,
    );
    liveReadings.add(record);
    if (liveReadings.length > 500) liveReadings.removeAt(0);
    if (historyStore == null || plantIds[plantName] == null) return;
    try {
      await historyStore!.insertReading(
        plantId: plantIds[plantName]!,
        deviceId: deviceId,
        reading: record,
      );
    } catch (_) {
      // A leitura continua disponível no histórico da sessão mesmo se o
      // Supabase estiver temporariamente indisponível.
    }
  }

  Future<void> _drainEsp32OfflineQueue(String baseUrl) async {
    if (offlineQueueProcessing || historyStore == null) return;
    final plantId = plantIds[plantName];
    if (plantId == null) return;
    offlineQueueProcessing = true;
    try {
      final items = await esp32Service.offlineQueue(
        baseUrl: baseUrl,
        limit: 20,
      );
      if (items.isEmpty) return;
      final confirmed = <String>[];
      for (final item in items) {
        try {
          if (item.id.isEmpty) continue;
          if (processedOfflineQueueIds.contains(item.id)) {
            confirmed.add(item.id);
            continue;
          }
          final body = jsonDecode(item.body);
          if (body is! Map) continue;
          if (item.type == 'telemetria') {
            final sensors = body['sensores'];
            if (sensors is! Map) continue;
            final record = SensorReadingRecord(
              soilMoisture: _telemetryDouble(sensors['umidade_solo']),
              temperature: _telemetryDouble(sensors['temperatura']),
              airHumidity: _telemetryDouble(sensors['umidade_ar']),
              illuminance: _telemetryDouble(sensors['luminosidade']),
              recordedAt: _queueTimestamp(body['timestamp']),
            );
            await historyStore!.insertReading(
              plantId: plantId,
              deviceId: body['device_id']?.toString() ?? '',
              reading: record,
              sourceId: item.id,
            );
          } else if (item.type == 'evento') {
            final event = body['evento']?.toString() ?? '';
            if (event.contains('finalizada') ||
                event.contains('cancelada') ||
                event == 'irrigacao_bloqueada_sem_agua') {
              await _handleEsp32Event(
                event,
                eventStartedAt: (body['inicio'] as num?)?.toInt(),
                eventDuration: (body['duracao'] as num?)?.toInt(),
                eventValve: (body['valvula'] as num?)?.toInt(),
                sourceId: item.id,
                eventDeviceId: body['device_id']?.toString(),
              );
            }
          }
          processedOfflineQueueIds.add(item.id);
          if (processedOfflineQueueIds.length > 2048) {
            processedOfflineQueueIds.remove(processedOfflineQueueIds.first);
          }
          confirmed.add(item.id);
        } catch (_) {
          // Mantém o item na fila para uma nova tentativa.
        }
      }
      if (confirmed.isNotEmpty) {
        await esp32Service.acknowledgeOfflineQueue(
          baseUrl: baseUrl,
          ids: confirmed,
        );
      }
    } catch (error) {
      debugPrint('Falha ao processar fila offline do ESP32: $error');
    } finally {
      offlineQueueProcessing = false;
    }
  }

  DateTime _queueTimestamp(Object? value) {
    final seconds = value is num ? value.toInt() : 0;
    if (seconds > 100000) {
      return DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
    }
    return DateTime.now();
  }

  final _sensorNotificationStates = <String, bool>{};

  Future<PlantNotificationPreferences>
  _loadTelemetryNotificationPreferences() async {
    final plantId = plantIds[plantName];
    if (plantId == null || notificationStore == null) {
      return const PlantNotificationPreferences();
    }
    try {
      return await notificationStore!.load(plantId);
    } catch (_) {
      return const PlantNotificationPreferences();
    }
  }

  Future<void> _evaluateSensorNotifications(
    SensorReading reading, {
    required bool bmeOk,
    required bool vemlOk,
  }) async {
    final preferences = await _loadTelemetryNotificationPreferences();
    final isManual = irrigationMode == 'Manual';
    final lightPercentage =
        (reading.illuminance / _MockAppShellState._configuredVemlMaxLux * 100)
            .clamp(0.0, 100.0);
    final idealLight = plantLightIdeals[plantName] ?? 60;
    final insufficientLightLimit = preferences.insufficientLightLimit.clamp(
      0.0,
      100.0,
    );
    final hour = DateTime.now().hour;
    final lightNotificationsAllowed = hour >= 5 && hour < 17;
    final conditions = <String, bool>{
      'light_excess':
          lightNotificationsAllowed &&
          vemlOk &&
          preferences.excessiveLight &&
          lightPercentage > preferences.excessiveLightLimit,
      'light_insufficient':
          lightNotificationsAllowed &&
          vemlOk &&
          preferences.insufficientLight &&
          lightPercentage < idealLight * insufficientLightLimit / 100,
      'thermal':
          bmeOk &&
          preferences.thermalStress &&
          reading.temperature >= preferences.thermalMax,
      'soil':
          isManual &&
          preferences.drySoil &&
          reading.soilMoisture <= preferences.drySoilLimit,
      'air':
          isManual &&
          preferences.dryAir &&
          reading.airHumidity <= preferences.dryAirLimit,
      // Alerta crítico padrão do sistema: não depende das preferências.
      'water': reading.lowWater,
    };
    final messages =
        <String, ({String title, String body, IconData icon, int id})>{
          'light_excess': (
            title: 'Luminosidade excedente',
            body: 'A luminosidade está acima do limite configurado.',
            icon: Icons.wb_sunny_outlined,
            id: 3301,
          ),
          'light_insufficient': (
            title: 'Luminosidade insuficiente',
            body: 'A luminosidade está abaixo do valor ideal da planta.',
            icon: Icons.wb_cloudy_outlined,
            id: 3306,
          ),
          'thermal': (
            title: 'Estresse térmico',
            body: 'A temperatura está acima do limite configurado.',
            icon: Icons.thermostat_outlined,
            id: 3302,
          ),
          'soil': (
            title: 'Solo seco — hora de regar',
            body: 'A umidade do solo está abaixo do limite configurado.',
            icon: Icons.water_drop_outlined,
            id: 3303,
          ),
          'air': (
            title: 'Sugestão de nebulização',
            body: 'A umidade do ar está abaixo do limite configurado.',
            icon: Icons.cloud_outlined,
            id: 3304,
          ),
          'water': (
            title: 'Reservatório vazio ou com pouca água',
            body: 'Reabasteça o reservatório. A irrigação será bloqueada por segurança.',
            icon: Icons.water_damage_outlined,
            id: 3305,
          ),
        };
    for (final entry in conditions.entries) {
      final wasActive = _sensorNotificationStates[entry.key] ?? false;
      _sensorNotificationStates[entry.key] = entry.value;
      if (entry.value && !wasActive) {
        final message = messages[entry.key]!;
        await _addAppNotification(
          title: message.title,
          message: message.body,
          icon: message.icon,
          critical: entry.key == 'water',
          systemId: message.id,
        );
      }
    }
  }

  Future<void> _handleEsp32Event(
    String event, {
    String? reportedMode,
    int? eventStartedAt,
    int? eventDuration,
    int? eventValve,
    String? sourceId,
    String? eventDeviceId,
  }) async {
    final plantId = plantIds[plantName];
    final isTimeFinished = event == 'irrigacao_finalizada_tempo_encerrado';
    final isHumidityFinished = event == 'irrigacao_finalizada_por_umidade';
    final isHumiditySafetyFinished =
        event == 'irrigacao_finalizada_por_seguranca_umidade';
    final isSafetyFinished = event == 'irrigacao_finalizada_por_seguranca';
    final isReservoirEmptyCancellation =
        event == 'irrigacao_cancelada_reservatorio_vazio';
    final isBlockedByWater = event == 'irrigacao_bloqueada_sem_agua';
    final isSafetyEvent = isSafetyFinished || isHumiditySafetyFinished;
    final isManual = (reportedMode ?? irrigationMode.toLowerCase()) == 'manual';
    if (isTimeFinished ||
        isHumidityFinished ||
        isSafetyEvent ||
        isReservoirEmptyCancellation) {
      PlantNotificationPreferences? preferences;
      if (plantId != null && notificationStore != null) {
        try {
          preferences = await notificationStore!.load(plantId);
        } catch (_) {
          preferences = null;
        }
      }
      final shouldNotify = isSafetyEvent || isReservoirEmptyCancellation
          ? preferences?.safetyWatchdog ?? true
          : isManual
          ? preferences?.manualCompleted ?? true
          : preferences?.irrigationCompleted ?? true;
      _programmedIrrigationNotification =
          shouldNotify && !isManual && !isReservoirEmptyCancellation;
      if (shouldNotify) {
        await _addAppNotification(
          title: isReservoirEmptyCancellation
              ? 'Irrigação cancelada'
              : isManual && isSafetyEvent
              ? 'Trava de segurança acionada'
              : isManual
              ? 'Irrigação manual finalizada'
              : 'Irrigação realizada',
          message: isReservoirEmptyCancellation
              ? 'A irrigação foi cancelada porque o reservatório ficou sem água.'
              : isManual && isSafetyEvent
              ? 'A irrigação manual foi encerrada pelo tempo máximo de segurança.'
              : isManual
              ? 'A irrigação manual terminou pelo tempo configurado.'
              : isHumiditySafetyFinished
              ? 'Modo: gatilho de segurança no modo umidade.'
              : isHumidityFinished
              ? 'Modo: umidade do solo; a umidade-alvo foi atingida.'
              : 'Modo: duração; o tempo configurado foi atingido.',
          icon: isSafetyEvent || isReservoirEmptyCancellation
              ? Icons.warning_amber_rounded
              : Icons.check_circle_outline,
          critical: isSafetyEvent || isReservoirEmptyCancellation,
          systemId: isSafetyEvent || isReservoirEmptyCancellation ? 3203 : 3202,
        );
      }
    }
    if (event.contains('finalizada') ||
        event.contains('cancelada') ||
        isBlockedByWater) {
      final record = IrrigationEventRecord(
        valve: (eventValve ?? lastKnownValve) == 1 ? 'valve_1' : 'valve_2',
        mode: (reportedMode ?? irrigationMode).toLowerCase(),
        startedAt: eventStartedAt != null && eventStartedAt > 100000
            ? DateTime.fromMillisecondsSinceEpoch(
                eventStartedAt * 1000,
                isUtc: true,
              ).toLocal()
            : DateTime.now(),
        durationSeconds: isManual ? null : eventDuration,
        status:
            isSafetyEvent || isReservoirEmptyCancellation || isBlockedByWater
            ? 'interrupted'
            : 'completed',
        cancellationReason: isReservoirEmptyCancellation || isBlockedByWater
            ? 'Reservatório vazio'
            : isSafetyEvent
            ? 'Segurança'
            : null,
      );
      liveEvents.insert(0, record);
      if (liveEvents.length > 100) liveEvents.removeLast();
      if (historyStore != null && plantId != null) {
        try {
          await historyStore!.insertEvent(
            plantId: plantId,
            deviceId: eventDeviceId ?? esp32BaseUrl ?? '',
            event: record,
            sourceId: sourceId,
          );
        } catch (_) {
          // O evento local continua visível mesmo sem conexão com o banco.
        }
      }
    }
  }

  bool get waterAvailable =>
      latestEsp32Reading != null && !latestEsp32Reading!.lowWater;

  Future<void> _toggleManualValve(int valve) async {
    if (!esp32Online ||
        esp32ConsecutiveFailures > 0 ||
        !waterAvailable ||
        esp32BaseUrl == null) {
      return;
    }
    final shouldStop = activeValve == valve;
    final automaticStop = plantManualAutomaticStop[plantName] ?? true;
    final configuredDuration = automaticStop
        ? plantManualDurations[plantName]
        : plantManualSafetyTimes[plantName];
    final durationSeconds = (configuredDuration ?? (automaticStop ? 30 : 120))
        .round();
    try {
      await esp32Service.sendCommand(
        baseUrl: esp32BaseUrl!,
        action: shouldStop ? 'parar' : 'iniciar',
        valve: valve,
        durationSeconds: durationSeconds,
      );
      if (mounted) {
        setState(() => activeValve = shouldStop ? null : valve);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            shouldStop
                ? 'Válvula $valve desativada.'
                : 'Válvula $valve ativada.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Não foi possível acionar a válvula: $error')),
      );
    }
  }

  double _telemetryDouble(Object? value) =>
      value is num ? value.toDouble() : double.nan;

  @override
  void dispose() {
    esp32TelemetryTimer?.cancel();
    historyScrollController.dispose();
    super.dispose();
  }

  Future<void> _loadPlants() async {
    // Ao usar o backend real, os dados antigos do protótipo local não
    // participam mais do fluxo e são removidos do dispositivo.
    try {
      final loadedRecords = await plantStore!.listPlants();
      // O seletor usa o nome como valor; nomes repetidos quebram o
      // DropdownButton. Mantemos apenas o primeiro registro exibido.
      final uniqueRecords = <String, SupabasePlantRecord>{};
      for (final record in loadedRecords) {
        uniqueRecords.putIfAbsent(record.name, () => record);
      }
      final records = uniqueRecords.values.toList();
      if (!mounted) return;
      setState(() {
        plantNames
          ..clear()
          ..addAll(records.map((record) => record.name));
        plantIds
          ..clear()
          ..addEntries(
            records.map((record) => MapEntry(record.name, record.id)),
          );
        plantModes
          ..clear()
          ..addEntries(
            records.map((record) => MapEntry(record.name, record.mode)),
          );
        plantValve2Modes
          ..clear()
          ..addEntries(
            records.map((record) => MapEntry(record.name, record.valve2Mode)),
          );
        plantFrequencies
          ..clear()
          ..addEntries(
            records.map(
              (record) => MapEntry(record.name, record.frequencyDays),
            ),
          );
        plantScheduleTimes
          ..clear()
          ..addEntries(
            records.map(
              (record) => MapEntry(record.name, record.scheduleTimes),
            ),
          );
        plantModeConfigurations
          ..clear()
          ..addEntries(
            records.map(
              (record) => MapEntry(record.name, {
                'Programado': record.programmedConfiguration,
                'Inteligente': record.intelligentConfiguration,
              }),
            ),
          );
        plantManualAutomaticStop
          ..clear()
          ..addEntries(
            records.map(
              (record) => MapEntry(record.name, record.manualAutomaticStop),
            ),
          );
        plantManualDurations
          ..clear()
          ..addEntries(
            records.map(
              (record) => MapEntry(record.name, record.manualDuration),
            ),
          );
        plantManualSafetyTimes
          ..clear()
          ..addEntries(
            records.map(
              (record) => MapEntry(record.name, record.manualSafetyTime),
            ),
          );
        plantFinishModes
          ..clear()
          ..addEntries(
            records.map((record) => MapEntry(record.name, record.finishMode)),
          );
        plantDurations
          ..clear()
          ..addEntries(
            records.map(
              (record) => MapEntry(record.name, record.durationSeconds),
            ),
          );
        plantSoilTriggers
          ..clear()
          ..addEntries(
            records.map((record) => MapEntry(record.name, record.soilTrigger)),
          );
        plantSoilTargets
          ..clear()
          ..addEntries(
            records.map(
              (record) => MapEntry(record.name, record.soilHumidityTarget),
            ),
          );
        plantLightIdeals
          ..clear()
          ..addEntries(
            records.map((record) => MapEntry(record.name, record.lightIdeal)),
          );
        plantName = plantNames.isEmpty ? '' : plantNames.first;
        irrigationMode = plantModes[plantName] ?? 'Inteligente';
        valve2Mode = _valve2DisplayName;
        isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao carregar plantas: $error')),
      );
    }
    return;
  }

  PlantModeConfiguration _configurationForMode(String name, String mode) {
    final configurations = plantModeConfigurations[name];
    return configurations?[mode] ??
        configurations?['Programado'] ??
        const PlantModeConfiguration(frequencyDays: 1, scheduleTimes: []);
  }

  void _activateModeConfiguration(String name, String mode) {
    final configuration = _configurationForMode(name, mode);
    plantFrequencies[name] = configuration.frequencyDays.toString();
    plantScheduleTimes[name] = List<ScheduleTimeInput>.of(
      configuration.scheduleTimes,
    );
    plantFinishModes[name] = configuration.finishMode;
    plantDurations[name] = configuration.durationSeconds;
    plantSoilTriggers[name] = configuration.soilTrigger;
    plantSoilTargets[name] = configuration.soilHumidityTarget;
  }

  void _setModeConfiguration(
    String name,
    String mode,
    PlantModeConfiguration configuration,
  ) {
    (plantModeConfigurations[name] ??= {})[mode] = configuration;
    if (plantModes[name] == mode || name == plantName) {
      _activateModeConfiguration(name, mode);
    }
  }

  Future<void> addPlant(String name) async {
    final normalizedName = name.trim();
    if (normalizedName.isEmpty) return;
    final initialConfiguration = PlantModeConfiguration(
      frequencyDays: int.tryParse(pendingFrequency) ?? 1,
      finishMode: pendingFinishMode == 'Umidade' ? 'soil_humidity' : 'duration',
      durationSeconds: pendingDurationSeconds,
      soilTrigger: pendingSoilTrigger,
      soilHumidityTarget: pendingSoilHumidityTarget,
      scheduleTimes: List<ScheduleTimeInput>.of(pendingScheduleTimes),
    );
    if (plantNames.contains(normalizedName)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Essa planta já está cadastrada.')),
        );
      }
      return;
    }
    final id = await plantStore!.createPlant(
      name: normalizedName,
      scientificName: pendingScientificName.trim().isEmpty
          ? null
          : pendingScientificName.trim(),
      mode: irrigationMode,
      valve2Mode: _valve2DisplayName,
      frequencyDays: int.tryParse(pendingFrequency) ?? 1,
      finishMode: pendingFinishMode,
      durationSeconds: pendingDurationSeconds,
      soilTrigger: pendingSoilTrigger,
      soilHumidityTarget: pendingSoilHumidityTarget,
      lightIdeal: pendingLightIdeal,
      scheduleTimes: pendingScheduleTimes,
    );
    for (final storedMode in const ['programmed', 'intelligent']) {
      await plantStore!.saveConfiguration(
        plantId: id,
        mode: irrigationMode,
        valve2Mode: _valve2DisplayName,
        configurationMode: storedMode,
        frequencyDays: int.tryParse(pendingFrequency) ?? 1,
        finishMode: pendingFinishMode,
        durationSeconds: pendingDurationSeconds,
        soilTrigger: pendingSoilTrigger,
        soilHumidityTarget: pendingSoilHumidityTarget,
        lightIdeal: pendingLightIdeal,
        scheduleTimes: pendingScheduleTimes,
      );
    }
    if (pendingImagePath != null && pendingImagePath!.isNotEmpty) {
      try {
        await plantStore!.uploadPlantPhoto(
          plantId: id,
          localPath: pendingImagePath!,
        );
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Planta salva, mas a foto não foi enviada: $error'),
            ),
          );
        }
      }
    }
    if (notificationStore != null) {
      await notificationStore!.save(id, const PlantNotificationPreferences());
    }
    if (!mounted) return;
    setState(() {
      plantNames.add(normalizedName);
      plantIds[normalizedName] = id;
      plantName = normalizedName;
      plantModes[normalizedName] = irrigationMode;
      plantValve2Modes[normalizedName] = _valve2DisplayName;
      plantFrequencies[normalizedName] = pendingFrequency;
      plantScheduleTimes[normalizedName] = pendingScheduleTimes;
      plantModeConfigurations[normalizedName] = {
        'Programado': initialConfiguration,
        'Inteligente': initialConfiguration,
      };
      plantLightIdeals[normalizedName] = pendingLightIdeal;
      isLoading = false;
      isAddingPlant = false;
    });
    return;
  }

  void _selectPlant(String name) {
    setState(() {
      plantName = name;
      irrigationMode = plantModes[name] ?? 'Inteligente';
      valve2Mode = _valve2DisplayName;
    });
  }

  void _changeMode(String mode) {
    setState(() {
      irrigationMode = mode;
      plantModes[plantName] = mode;
      _activateModeConfiguration(plantName, mode);
    });
  }

  void _changeValve2(String value) {
    setState(() {
      valve2Mode = _valve2DisplayName;
      plantValve2Modes[plantName] = _valve2DisplayName;
    });
  }

  void _changeFrequency(String value) {
    setState(() => plantFrequencies[plantName] = value);
  }

  Future<void> _saveControlConfiguration(
    IrrigationControlConfiguration configuration, {
    String? scientificName,
    String? imagePath,
  }) async {
    final configurationMode = configuration.mode == 'Inteligente'
        ? 'Inteligente'
        : 'Programado';
    final modeConfiguration = PlantModeConfiguration(
      frequencyDays: configuration.frequencyDays,
      finishMode: configuration.finishMode == 'Umidade'
          ? 'soil_humidity'
          : 'duration',
      durationSeconds: configuration.durationSeconds,
      soilTrigger: configuration.soilTrigger,
      soilHumidityTarget: configuration.soilHumidityTarget,
      scheduleTimes: List<ScheduleTimeInput>.of(configuration.scheduleTimes),
    );
    _setModeConfiguration(plantName, configurationMode, modeConfiguration);
    plantFrequencies[plantName] = configuration.frequencyDays.toString();
    plantScheduleTimes[plantName] = List<ScheduleTimeInput>.of(
      configuration.scheduleTimes,
    );
    plantManualAutomaticStop[plantName] = configuration.manualAutomaticStop;
    plantManualDurations[plantName] = configuration.manualDuration;
    plantManualSafetyTimes[plantName] = configuration.manualSafetyTime;
    plantFinishModes[plantName] = configuration.finishMode == 'Umidade'
        ? 'soil_humidity'
        : 'duration';
    plantDurations[plantName] = configuration.durationSeconds;
    plantSoilTriggers[plantName] = configuration.soilTrigger;
    plantSoilTargets[plantName] = configuration.soilHumidityTarget;
    plantLightIdeals[plantName] = configuration.lightIdeal;
    final id = plantIds[plantName];
    if (id != null) {
      await plantStore!.saveConfiguration(
        plantId: id,
        mode: configuration.mode,
        configurationMode: configurationMode == 'Inteligente'
            ? 'intelligent'
            : 'programmed',
        valve2Mode: _valve2DisplayName,
        frequencyDays: configuration.frequencyDays,
        finishMode: configuration.finishMode,
        durationSeconds: configuration.durationSeconds,
        soilTrigger: configuration.soilTrigger,
        soilHumidityTarget: configuration.soilHumidityTarget,
        lightIdeal: configuration.lightIdeal,
        scheduleTimes: configuration.scheduleTimes,
        manualAutomaticStop: configuration.manualAutomaticStop,
        manualDuration: configuration.manualDuration.round(),
        manualSafetyTime: configuration.manualSafetyTime.round(),
      );
      if (scientificName != null || imagePath != null) {
        await plantStore!.updateIdentification(
          plantId: id,
          scientificName: scientificName,
          aiIdentified: true,
        );
        if (imagePath != null && imagePath.isNotEmpty) {
          try {
            await plantStore!.uploadPlantPhoto(
              plantId: id,
              localPath: imagePath,
            );
          } catch (error) {
            debugPrint('Falha ao enviar foto da planta: $error');
          }
        }
      }
    }
    if (esp32Online && esp32BaseUrl != null) {
      try {
        await esp32Service.sendConfiguration(
          baseUrl: esp32BaseUrl!,
          configuration: _esp32ConfigurationPayload(configuration),
        );
      } catch (_) {
        // A configuração pode continuar salva no Supabase quando o ESP32
        // estiver indisponível; ela será reenviada na próxima sincronização.
      }
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Configuração de irrigação salva.')),
    );
  }

  Map<String, dynamic> _esp32ConfigurationPayload(
    IrrigationControlConfiguration configuration,
  ) => {
    'modo': switch (configuration.mode) {
      'Manual' => 'manual',
      'Programado' => 'programado',
      _ => 'programado',
    },
    'intervalo_dias': configuration.frequencyDays,
    'manual_desativacao_automatica': configuration.manualAutomaticStop,
    'manual_duracao_segundos': configuration.manualDuration.round(),
    'manual_tempo_seguranca_segundos': configuration.manualSafetyTime.round(),
    'finalizar_por_umidade': configuration.finishMode == 'Umidade',
    'gatilho_umidade_solo': configuration.soilTrigger,
    'alvo_umidade_solo': configuration.soilHumidityTarget,
    'horarios': [
      for (final item in configuration.scheduleTimes)
        {
          'habilitado': true,
          'hora': int.tryParse(item.timeOfDay.split(':').first) ?? 0,
          'minuto': int.tryParse(item.timeOfDay.split(':').last) ?? 0,
          'duracao': item.durationSeconds ?? 30,
          'valvula': item.valve == 'valve_1' ? 1 : 2,
          'finalizar_por_umidade': item.finishMode == 'soil_humidity',
          'gatilho_umidade_solo': item.soilTrigger,
          'alvo_umidade_solo': item.soilHumidityTarget,
        },
    ],
  };

  Future<void> editPlantName() async {
    final oldName = plantName;
    final newName = await showDialog<String>(
      context: context,
      builder: (_) => _EditPlantNameDialog(initialName: plantName),
    );
    if (newName == null || newName.isEmpty) return;
    setState(() {
      final index = plantNames.indexOf(plantName);
      if (index >= 0) plantNames[index] = newName;
      plantName = newName;
    });
    final id = plantIds[oldName];
    if (id != null) {
      await plantStore!.renamePlant(id, newName);
    }
  }

  Future<void> _saveWizardConfiguration(
    PlantSetupConfiguration configuration,
  ) async {
    await _saveControlConfiguration(
      IrrigationControlConfiguration(
        mode: configuration.mode,
        valve2Mode: _valve2DisplayName,
        frequencyDays: configuration.frequencyDays,
        finishMode: configuration.finishMode,
        durationSeconds: configuration.durationSeconds,
        soilTrigger: configuration.soilTrigger,
        soilHumidityTarget: configuration.soilHumidityTarget,
        scheduleTimes: configuration.scheduleTimes,
        manualAutomaticStop: plantManualAutomaticStop[plantName] ?? true,
        manualDuration: plantManualDurations[plantName] ?? 30,
        manualSafetyTime: plantManualSafetyTimes[plantName] ?? 120,
        lightIdeal: configuration.lightIdeal,
      ),
      scientificName: configuration.scientificName.trim().isEmpty
          ? null
          : configuration.scientificName.trim(),
      imagePath: configuration.imagePath,
    );
  }

  String? _nextIrrigationLabel() {
    if (irrigationMode == 'Manual') return null;
    final schedules = plantScheduleTimes[plantName] ?? const [];
    if (schedules.isEmpty) return 'Não configurada';
    final frequency = int.tryParse(plantFrequencies[plantName] ?? '1') ?? 1;
    final now = DateTime.now();
    DateTime? next;
    for (var day = 0; day <= frequency * 2 + 7; day++) {
      if (day % frequency != 0) continue;
      for (final schedule in schedules) {
        final parts = schedule.timeOfDay.split(':');
        final hour = int.tryParse(parts.first) ?? 0;
        final minute = int.tryParse(parts.length > 1 ? parts[1] : '0') ?? 0;
        final candidate = DateTime(
          now.year,
          now.month,
          now.day + day,
          hour,
          minute,
        );
        if (candidate.isAfter(now) &&
            (next == null || candidate.isBefore(next))) {
          next = candidate;
        }
      }
    }
    if (next == null) return 'Não configurada';
    final time =
        '${next.hour.toString().padLeft(2, '0')}:${next.minute.toString().padLeft(2, '0')}';
    if (next.day == now.day &&
        next.month == now.month &&
        next.year == now.year) {
      return 'Hoje às $time';
    }
    if (next.day == now.day + 1 &&
        next.month == now.month &&
        next.year == now.year) {
      return 'Amanhã às $time';
    }
    return '${next.day.toString().padLeft(2, '0')}/${next.month.toString().padLeft(2, '0')} às $time';
  }

  @override
  Widget build(BuildContext context) {
    if (isLoading) {
      return const Scaffold(
        backgroundColor: _background,
        body: Center(child: CircularProgressIndicator(color: _green)),
      );
    }

    if (plantNames.isEmpty || isAddingPlant) {
      return PlantSetupWizardScreen(
        onPlantCreated: addPlant,
        initialPlantName: '',
        skipEspSetup: false,
        onConfigurationSaved: (configuration) async {
          setState(() {
            irrigationMode = configuration.mode;
            valve2Mode = configuration.valve2Mode;
            pendingFinishMode = configuration.finishMode;
            pendingDurationSeconds = configuration.durationSeconds;
            pendingSoilTrigger = configuration.soilTrigger;
            pendingSoilHumidityTarget = configuration.soilHumidityTarget;
            pendingLightIdeal = configuration.lightIdeal;
            pendingScheduleTimes = configuration.scheduleTimes;
            pendingScientificName = configuration.scientificName;
            pendingImagePath = configuration.imagePath;
          });
        },
        onFrequencySaved: (frequency) => pendingFrequency = frequency,
        onCancel: null,
      );
    }

    if (isEditingPlant) {
      return PlantSetupWizardScreen(
        onPlantCreated: _finishPlantEdit,
        initialPlantName: plantName,
        skipEspSetup: true,
        initialMode: irrigationMode,
        initialValve2Mode: valve2Mode,
        initialFrequency: plantFrequencies[plantName],
        initialScheduleTimes: plantScheduleTimes[plantName],
        initialFinishMode: _initialFinishModeForPlant(),
        initialDurationSeconds: _initialDurationForPlant(),
        initialSoilTrigger: _initialSoilTriggerForPlant(),
        initialSoilHumidityTarget: _initialSoilTargetForPlant(),
        initialLightIdeal: plantLightIdeals[plantName],
        initialProgrammedConfiguration: _configurationForMode(
          plantName,
          'Programado',
        ),
        initialIntelligentConfiguration: _configurationForMode(
          plantName,
          'Inteligente',
        ),
        onCancel: () => setState(() => isEditingPlant = false),
        onConfigurationSaved: (configuration) async {
          setState(() {
            irrigationMode = configuration.mode;
            valve2Mode = configuration.valve2Mode;
            pendingFinishMode = configuration.finishMode;
            pendingDurationSeconds = configuration.durationSeconds;
            pendingSoilTrigger = configuration.soilTrigger;
            pendingSoilHumidityTarget = configuration.soilHumidityTarget;
            pendingScheduleTimes = configuration.scheduleTimes;
            pendingScientificName = configuration.scientificName;
            pendingImagePath = configuration.imagePath;
          });
          await _saveWizardConfiguration(configuration);
        },
        onFrequencySaved: _changeFrequency,
      );
    }

    final pages = [
      HomeDashboardScreenV2(
        plantName: plantName,
        plants: plantNames,
        irrigationMode: irrigationMode,
        valve2Mode: valve2Mode,
        latestReading: latestEsp32Reading,
        bmeSensorOk: bmeSensorOk,
        vemlSensorOk: vemlSensorOk,
        nextIrrigation: _nextIrrigationLabel(),
        esp32Online: esp32Online,
        esp32ConsecutiveFailures: esp32ConsecutiveFailures,
        lastEsp32TelemetryAt: lastEsp32TelemetryAt,
        waterAvailable: waterAvailable,
        activeValve: activeValve,
        onManualCommand: _toggleManualValve,
        onPlantSelected: _selectPlant,
        onEditName: editPlantName,
        onAddPlant: () => setState(() => isAddingPlant = true),
        onValve2Changed: _changeValve2,
      ),
      IrrigationControlMockScreen(
        plantName: plantName,
        plants: plantNames,
        initialMode: irrigationMode,
        initialValve2Mode: valve2Mode,
        initialFrequency: plantFrequencies[plantName] ?? '1',
        initialScheduleTimes: plantScheduleTimes[plantName] ?? const [],
        programmedConfiguration: _configurationForMode(plantName, 'Programado'),
        intelligentConfiguration: _configurationForMode(
          plantName,
          'Inteligente',
        ),
        initialManualAutomaticStop: plantManualAutomaticStop[plantName] ?? true,
        initialManualDuration: plantManualDurations[plantName] ?? 30,
        initialManualSafetyTime: plantManualSafetyTimes[plantName] ?? 120,
        initialLightIdeal: plantLightIdeals[plantName] ?? 60,
        esp32Online: esp32Online,
        esp32ConsecutiveFailures: esp32ConsecutiveFailures,
        waterAvailable: waterAvailable,
        activeValve: activeValve,
        onManualCommand: _toggleManualValve,
        onPlantSelected: _selectPlant,
        onEditName: editPlantName,
        onAddPlant: () => setState(() => isAddingPlant = true),
        onModeChanged: _changeMode,
        onValve2Changed: _changeValve2,
        onFrequencyChanged: _changeFrequency,
        onSave: _saveControlConfiguration,
      ),
      HistoryMockScreen(
        key: ValueKey<String>('history-$plantName'),
        plantName: plantName,
        plants: plantNames,
        plantId: plantIds[plantName],
        historyStore: historyStore,
        liveReadings: liveReadings,
        liveEvents: liveEvents,
        scrollController: historyScrollController,
        onPlantSelected: _selectPlant,
        onAddPlant: () => setState(() => isAddingPlant = true),
        onHistoryCleared: () => setState(() => liveEvents.clear()),
      ),
      PlantInfoMockScreen(
        plantName: plantName,
        plantId: plantIds[plantName],
        plantLightIdeal: plantLightIdeals[plantName] ?? 60,
        irrigationMode: irrigationMode,
        notificationStore: notificationStore,
        historyStore: historyStore,
        onHistoryCleared: () => setState(() => liveEvents.clear()),
        onSignOut: () => Supabase.instance.client.auth.signOut(),
        onEdit: () => setState(() => isEditingPlant = true),
        onRename: _renameSelectedPlant,
        onDelete: _deleteSelectedPlant,
        esp32WifiName: esp32WifiName,
        esp32BaseUrl: esp32BaseUrl,
      ),
    ];

    return Scaffold(
      backgroundColor: _background,
      body: SafeArea(child: pages[selectedIndex]),
      bottomNavigationBar: MockBottomNavigation(
        selectedIndex: selectedIndex,
        onSelected: (index) => setState(() => selectedIndex = index),
      ),
    );
  }

  Future<void> _renameSelectedPlant(String name) async {
    final normalized = name.trim();
    if (normalized.isEmpty || normalized == plantName) return;
    setState(() {
      final index = plantNames.indexOf(plantName);
      final id = plantIds.remove(plantName);
      if (index >= 0) plantNames[index] = normalized;
      final mode = plantModes.remove(plantName);
      final valve = plantValve2Modes.remove(plantName);
      final frequency = plantFrequencies.remove(plantName);
      final scheduleTimes = plantScheduleTimes.remove(plantName);
      final modeConfigurations = plantModeConfigurations.remove(plantName);
      final finishMode = plantFinishModes.remove(plantName);
      final duration = plantDurations.remove(plantName);
      final soilTrigger = plantSoilTriggers.remove(plantName);
      final soilTarget = plantSoilTargets.remove(plantName);
      if (mode != null) plantModes[normalized] = mode;
      if (valve != null) plantValve2Modes[normalized] = valve;
      if (frequency != null) plantFrequencies[normalized] = frequency;
      if (scheduleTimes != null) {
        plantScheduleTimes[normalized] = scheduleTimes;
      }
      if (modeConfigurations != null) {
        plantModeConfigurations[normalized] = modeConfigurations;
      }
      if (finishMode != null) plantFinishModes[normalized] = finishMode;
      if (duration != null) plantDurations[normalized] = duration;
      if (soilTrigger != null) plantSoilTriggers[normalized] = soilTrigger;
      if (soilTarget != null) plantSoilTargets[normalized] = soilTarget;
      if (id != null) plantIds[normalized] = id;
      plantName = normalized;
    });
    final id = plantIds[normalized];
    if (id != null) {
      await plantStore!.renamePlant(id, normalized);
    }
  }

  Future<void> _finishPlantEdit(String name) async {
    await _renameSelectedPlant(name);
    setState(() => isEditingPlant = false);
  }

  Future<void> _deleteSelectedPlant() async {
    final id = plantIds[plantName];
    if (esp32BaseUrl != null) {
      try {
        await esp32Service.reset(baseUrl: esp32BaseUrl!);
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Não foi possível resetar o ESP32 antes da exclusão.',
              ),
            ),
          );
        }
      }
    }
    setState(() {
      plantNames.remove(plantName);
      plantModes.remove(plantName);
      plantValve2Modes.remove(plantName);
      plantFrequencies.remove(plantName);
      plantScheduleTimes.remove(plantName);
      plantModeConfigurations.remove(plantName);
      plantFinishModes.remove(plantName);
      plantDurations.remove(plantName);
      plantSoilTriggers.remove(plantName);
      plantSoilTargets.remove(plantName);
      plantIds.remove(plantName);
      plantName = plantNames.isEmpty ? '' : plantNames.first;
      if (plantName.isNotEmpty) {
        irrigationMode = plantModes[plantName] ?? 'Inteligente';
        valve2Mode = _valve2DisplayName;
      }
      selectedIndex = 0;
    });
    if (id != null) {
      await plantStore!.deletePlant(id);
    }
  }

  String? _initialFinishModeForPlant() => plantFinishModes[plantName];

  int? _initialDurationForPlant() => plantDurations[plantName];

  double? _initialSoilTriggerForPlant() => plantSoilTriggers[plantName];

  double? _initialSoilTargetForPlant() => plantSoilTargets[plantName];
}

class _EditPlantNameDialog extends StatefulWidget {
  const _EditPlantNameDialog({required this.initialName});
  final String initialName;

  @override
  State<_EditPlantNameDialog> createState() => _EditPlantNameDialogState();
}

class _EditPlantNameDialogState extends State<_EditPlantNameDialog> {
  late final TextEditingController controller;

  @override
  void initState() {
    super.initState();
    controller = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Editar nome da planta'),
    content: TextField(
      controller: controller,
      autofocus: true,
      maxLength: 32,
      decoration: const InputDecoration(labelText: 'Nome da planta'),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, controller.text.trim()),
        child: const Text('Salvar'),
      ),
    ],
  );
}

class PlantSetupWizardScreen extends StatefulWidget {
  const PlantSetupWizardScreen({
    required this.onPlantCreated,
    required this.onConfigurationSaved,
    required this.onFrequencySaved,
    required this.initialPlantName,
    required this.skipEspSetup,
    this.onCancel,
    this.initialMode,
    this.initialValve2Mode,
    this.initialFrequency,
    this.initialScheduleTimes,
    this.initialFinishMode,
    this.initialDurationSeconds,
    this.initialSoilTrigger,
    this.initialSoilHumidityTarget,
    this.initialLightIdeal,
    this.initialProgrammedConfiguration,
    this.initialIntelligentConfiguration,
    super.key,
  });
  final Future<void> Function(String) onPlantCreated;
  final Future<void> Function(PlantSetupConfiguration) onConfigurationSaved;
  final ValueChanged<String> onFrequencySaved;
  final String initialPlantName;
  final bool skipEspSetup;
  final VoidCallback? onCancel;
  final String? initialMode;
  final String? initialValve2Mode;
  final String? initialFrequency;
  final List<ScheduleTimeInput>? initialScheduleTimes;
  final String? initialFinishMode;
  final int? initialDurationSeconds;
  final double? initialSoilTrigger;
  final double? initialSoilHumidityTarget;
  final double? initialLightIdeal;
  final PlantModeConfiguration? initialProgrammedConfiguration;
  final PlantModeConfiguration? initialIntelligentConfiguration;

  @override
  State<PlantSetupWizardScreen> createState() => _PlantSetupWizardScreenState();
}

class PlantSetupConfiguration {
  const PlantSetupConfiguration({
    required this.mode,
    required this.valve2Mode,
    required this.frequencyDays,
    required this.finishMode,
    required this.durationSeconds,
    required this.soilTrigger,
    required this.soilHumidityTarget,
    required this.lightIdeal,
    required this.scheduleTimes,
    this.scientificName = '',
    this.imagePath,
  });

  final String mode;
  final String valve2Mode;
  final int frequencyDays;
  final String finishMode;
  final int durationSeconds;
  final double soilTrigger;
  final double soilHumidityTarget;
  final double lightIdeal;
  final List<ScheduleTimeInput> scheduleTimes;
  final String scientificName;
  final String? imagePath;
}

class _PlantSetupWizardScreenState extends State<PlantSetupWizardScreen> {
  final popularController = TextEditingController();
  final scientificController = TextEditingController();
  final wifiController = TextEditingController();
  final passwordController = TextEditingController();
  final wateringTimeController = TextEditingController();
  int step = 0;
  bool photoMode = true;
  bool aiSuggestionAccepted = true;
  bool paired = false;
  bool wifiSettingsOpened = false;
  bool espAccessPointConnected = false;
  bool wifiSaved = false;
  bool checkingEsp32 = false;
  bool scanningWifi = false;
  bool selectingPlantImage = false;
  bool aiAnalyzing = false;
  bool finishingSetup = false;
  bool showWifiPassword = false;
  XFile? selectedPlantImage;
  int plantImageRevision = 0;
  AiPlantSuggestion? aiSuggestion;
  final imagePicker = ImagePicker();
  final esp32Service = Esp32LocalService();
  late final AiPlantService aiPlantService;
  final scannedWifiNetworks = <Esp32WifiNetwork>[];
  String esp32BaseUrl = 'http://192.168.4.1';
  String selectedWifi = 'Minha Casa 2.4G';
  double light = 60;
  int wateringFrequency = 0;
  double irrigationDuration = 30;
  double soilTrigger = 35;
  double targetSoilMoisture = 50;
  String irrigationTarget = 'Duração';
  String valve2Mode = _valve2DisplayName;
  bool isEditingIntelligent = false;
  final scheduleTimes = <String>[];
  final scheduleDurations = <double>[];
  final scheduleValves = <String>[];
  final scheduleFinishModes = <String>[];
  final scheduleSoilTriggers = <double>[];
  final scheduleSoilTargets = <double>[];
  String irrigationMode = 'Inteligente';
  int frequencyDays = 1;
  bool manualAutomaticStop = true;
  double manualDuration = 30;
  double manualSafetyTime = 120;
  String potSize = 'small';

  @override
  void initState() {
    super.initState();
    aiPlantService = AiPlantService(Supabase.instance.client);
    if (widget.initialPlantName.isNotEmpty) {
      popularController.text = widget.initialPlantName;
      photoMode = false;
    }
    if (widget.initialMode != null) {
      irrigationMode = widget.initialMode!;
      aiSuggestionAccepted = widget.initialMode == 'Inteligente';
    }
    if (widget.initialValve2Mode != null) {
      valve2Mode = _valve2DisplayName;
    }
    if (widget.initialFrequency != null) {
      frequencyDays = int.tryParse(widget.initialFrequency!) ?? frequencyDays;
    }
    if (widget.initialFinishMode != null) {
      irrigationTarget = widget.initialFinishMode == 'soil_humidity'
          ? 'Umidade'
          : 'Duração';
    }
    if (widget.initialDurationSeconds != null) {
      irrigationDuration = widget.initialDurationSeconds!.toDouble();
    }
    if (widget.initialSoilTrigger != null) {
      soilTrigger = widget.initialSoilTrigger!.clamp(10.0, 80.0).toDouble();
    }
    if (widget.initialSoilHumidityTarget != null) {
      targetSoilMoisture = widget.initialSoilHumidityTarget!
          .clamp(20.0, 95.0)
          .toDouble();
    }
    if (widget.initialLightIdeal != null) {
      light = widget.initialLightIdeal!;
    }
    final initialTimes = widget.initialScheduleTimes;
    if (initialTimes != null && initialTimes.isNotEmpty) {
      scheduleTimes
        ..clear()
        ..addAll(initialTimes.map((item) => item.timeOfDay));
      scheduleDurations
        ..clear()
        ..addAll(
          initialTimes.map((item) => (item.durationSeconds ?? 30).toDouble()),
        );
      scheduleValves
        ..clear()
        ..addAll(initialTimes.map((item) => item.valve));
      scheduleFinishModes
        ..clear()
        ..addAll(initialTimes.map((item) => item.finishMode));
      scheduleSoilTriggers
        ..clear()
        ..addAll(
          initialTimes.map(
            (item) => item.soilTrigger.clamp(10.0, 80.0).toDouble(),
          ),
        );
      scheduleSoilTargets
        ..clear()
        ..addAll(
          initialTimes.map(
            (item) => item.soilHumidityTarget.clamp(20.0, 95.0).toDouble(),
          ),
        );
      wateringFrequency = initialTimes.length;
      final first = initialTimes.first;
      irrigationTarget = first.finishMode == 'soil_humidity'
          ? 'Umidade'
          : 'Duração';
      soilTrigger = first.soilTrigger.clamp(10.0, 80.0).toDouble();
      targetSoilMoisture = first.soilHumidityTarget
          .clamp(20.0, 95.0)
          .toDouble();
      irrigationDuration = (first.durationSeconds ?? 30).toDouble();
    }
    final initialModeConfiguration = widget.initialMode == 'Inteligente'
        ? widget.initialIntelligentConfiguration
        : widget.initialProgrammedConfiguration;
    if (initialModeConfiguration != null) {
      _applyModeConfiguration(initialModeConfiguration);
    }
  }

  void _applyModeConfiguration(PlantModeConfiguration configuration) {
    frequencyDays = configuration.frequencyDays;
    irrigationTarget = configuration.finishMode == 'soil_humidity'
        ? 'Umidade'
        : 'Duração';
    irrigationDuration = configuration.durationSeconds.toDouble();
    soilTrigger = configuration.soilTrigger.clamp(10.0, 80.0).toDouble();
    targetSoilMoisture = configuration.soilHumidityTarget
        .clamp(20.0, 95.0)
        .toDouble();
    scheduleTimes
      ..clear()
      ..addAll(configuration.scheduleTimes.map((item) => item.timeOfDay));
    scheduleDurations
      ..clear()
      ..addAll(
        configuration.scheduleTimes.map(
          (item) => (item.durationSeconds ?? 30).toDouble(),
        ),
      );
    scheduleValves
      ..clear()
      ..addAll(configuration.scheduleTimes.map((item) => item.valve));
    scheduleFinishModes
      ..clear()
      ..addAll(configuration.scheduleTimes.map((item) => item.finishMode));
    scheduleSoilTriggers
      ..clear()
      ..addAll(
        configuration.scheduleTimes.map(
          (item) => item.soilTrigger.clamp(10.0, 80.0).toDouble(),
        ),
      );
    scheduleSoilTargets
      ..clear()
      ..addAll(
        configuration.scheduleTimes.map(
          (item) => item.soilHumidityTarget.clamp(20.0, 95.0).toDouble(),
        ),
      );
    wateringFrequency = configuration.scheduleTimes.length;
  }

  @override
  void dispose() {
    popularController.dispose();
    scientificController.dispose();
    wifiController.dispose();
    passwordController.dispose();
    wateringTimeController.dispose();
    super.dispose();
  }

  String get plantName => photoMode
      ? (popularController.text.trim().isEmpty
            ? 'Minha planta'
            : popularController.text.trim())
      : popularController.text.trim();

  String _validFinishMode(String value) =>
      value == 'Duração' || value == 'Umidade' ? value : 'Duração';

  PlantSetupConfiguration get configuration => PlantSetupConfiguration(
    mode: aiSuggestionAccepted ? 'Inteligente' : irrigationMode,
    valve2Mode: _valve2DisplayName,
    frequencyDays: frequencyDays,
    finishMode:
        scheduleFinishModes.isNotEmpty &&
            scheduleFinishModes.first == 'soil_humidity'
        ? 'Umidade'
        : 'Duração',
    durationSeconds: irrigationDuration.round(),
    soilTrigger: scheduleSoilTriggers.isNotEmpty
        ? scheduleSoilTriggers.first
        : soilTrigger,
    soilHumidityTarget: scheduleSoilTargets.isNotEmpty
        ? scheduleSoilTargets.first
        : targetSoilMoisture,
    lightIdeal: light,
    scientificName: scientificController.text.trim(),
    imagePath: selectedPlantImage?.path,
    scheduleTimes: [
      for (var index = 0; index < scheduleTimes.length; index++)
        ScheduleTimeInput(
          timeOfDay: scheduleTimes[index],
          durationSeconds: scheduleDurations[index].round(),
          finishMode: scheduleFinishModes[index],
          soilTrigger: scheduleSoilTriggers[index],
          soilHumidityTarget: scheduleSoilTargets[index],
          valve: scheduleValves[index],
        ),
    ],
  );

  Future<void> _pickPlantImage() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt_outlined),
              title: const Text('Tirar foto'),
              onTap: () => Navigator.pop(sheetContext, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Escolher da galeria'),
              onTap: () => Navigator.pop(sheetContext, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null) return;
    setState(() => selectingPlantImage = true);
    try {
      final image = await imagePicker.pickImage(
        source: source,
        imageQuality: 85,
        maxWidth: 1600,
        maxHeight: 1600,
      );
      if (!mounted) return;
      if (image == null) {
        setState(() => selectingPlantImage = false);
        return;
      }
      final previousSuggestion = aiSuggestion;
      setState(() {
        selectedPlantImage = image;
        plantImageRevision++;
        aiSuggestion = null;
        aiSuggestionAccepted = true;
        irrigationMode = 'Inteligente';
        if (popularController.text.trim() == previousSuggestion?.popularName) {
          popularController.clear();
        }
        if (scientificController.text.trim() ==
            previousSuggestion?.scientificName) {
          scientificController.clear();
        }
        selectingPlantImage = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => selectingPlantImage = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Não foi possível selecionar a foto: $error')),
      );
    }
  }

  void _selectPlantByName() {
    setState(() {
      photoMode = false;
      selectedPlantImage = null;
      aiSuggestion = null;
      popularController.clear();
      scientificController.clear();
      aiSuggestionAccepted = true;
      irrigationMode = 'Inteligente';
      isEditingIntelligent = false;
    });
  }

  Future<void> _requestAiSuggestion() async {
    final popularName = popularController.text.trim();
    final scientificName = scientificController.text.trim();
    final imagePath = selectedPlantImage?.path;
    final hasName = popularName.isNotEmpty || scientificName.isNotEmpty;
    if (imagePath == null && !hasName) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Informe um nome ou selecione uma foto antes de avançar.',
          ),
        ),
      );
      return;
    }
    final wasReanalysis = aiSuggestion != null;
    setState(() {
      aiAnalyzing = true;
      isEditingIntelligent = false;
      if (wasReanalysis) step = 1;
    });
    try {
      final suggestion = await aiPlantService.diagnosePlant(
        imagePath: imagePath,
        popularName: popularName.isEmpty ? null : popularName,
        scientificName: scientificName.isEmpty ? null : scientificName,
        potSize: potSize,
      );
      if (!mounted) return;
      setState(() {
        aiSuggestion = suggestion;
        if (suggestion.popularName.isNotEmpty) {
          popularController.text = suggestion.popularName;
        }
        if (suggestion.scientificName.isNotEmpty) {
          scientificController.text = suggestion.scientificName;
        }
        light = suggestion.lightIdeal;
        frequencyDays = suggestion.frequencyDays;
        scheduleTimes
          ..clear()
          ..addAll(suggestion.scheduleTimes.map((item) => item.timeOfDay));
        scheduleDurations
          ..clear()
          ..addAll(
            suggestion.scheduleTimes.map(
              (item) => (item.durationSeconds ?? 30).toDouble(),
            ),
          );
        scheduleValves
          ..clear()
          ..addAll(suggestion.scheduleTimes.map((item) => item.valve));
        scheduleFinishModes
          ..clear()
          ..addAll(suggestion.scheduleTimes.map((item) => item.finishMode));
        scheduleSoilTriggers
          ..clear()
          ..addAll(
            suggestion.scheduleTimes.map(
              (item) => item.soilTrigger.clamp(10.0, 80.0).toDouble(),
            ),
          );
        scheduleSoilTargets
          ..clear()
          ..addAll(
            suggestion.scheduleTimes.map(
              (item) => item.soilHumidityTarget.clamp(20.0, 95.0).toDouble(),
            ),
          );
        wateringFrequency = suggestion.scheduleTimes.length;
        final firstSchedule = suggestion.scheduleTimes.first;
        irrigationTarget = firstSchedule.finishMode == 'soil_humidity'
            ? 'Umidade'
            : 'Dura\u00e7\u00e3o';
        soilTrigger = firstSchedule.soilTrigger.clamp(10.0, 80.0).toDouble();
        targetSoilMoisture = firstSchedule.soilHumidityTarget
            .clamp(20.0, 95.0)
            .toDouble();
        irrigationDuration = (firstSchedule.durationSeconds ?? 30).toDouble();
        irrigationMode = 'Inteligente';
        aiSuggestionAccepted = true;
        aiAnalyzing = false;
        step = 2;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        aiAnalyzing = false;
        if (wasReanalysis) step = 2;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Não foi possível analisar a planta: $error')),
      );
    }
  }

  Future<void> _connectToEsp32() async {
    setState(() => checkingEsp32 = true);
    await esp32Service.bindToWifiNetwork();
    final discoveredUrl = await esp32Service.discoverByMdns();
    if (discoveredUrl != null) esp32BaseUrl = discoveredUrl;
    final connected = await esp32Service.isReachable(baseUrl: esp32BaseUrl);
    if (!mounted) return;
    setState(() {
      checkingEsp32 = false;
      espAccessPointConnected = connected;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          connected ? 'ESP32 encontrado em $esp32BaseUrl.' : 'Não foi possível encontrar o ESP32. Conecte o celular ao Wi-Fi Irrigacao_Setup_XXXX e tente novamente.',
        ),
      ),
    );
    if (connected) await _scanEsp32Networks();
  }

  Future<void> _scanEsp32Networks() async {
    setState(() => scanningWifi = true);
    try {
      await esp32Service.bindToWifiNetwork();
      var networks = <Esp32WifiNetwork>[];
      Object? lastError;
      for (var attempt = 0; attempt < 2 && networks.isEmpty; attempt++) {
        try {
          networks = await esp32Service.scanNetworks(baseUrl: esp32BaseUrl);
          lastError = null;
        } catch (error) {
          lastError = error;
          if (attempt == 0) {
            await Future<void>.delayed(const Duration(milliseconds: 700));
          }
        }
      }
      if (networks.isEmpty && lastError != null) throw lastError;
      if (!mounted) return;
      setState(() {
        scannedWifiNetworks
          ..clear()
          ..addAll(networks);
        if (networks.isNotEmpty) selectedWifi = networks.first.ssid;
        scanningWifi = false;
      });
      if (networks.isEmpty && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Nenhuma rede Wi-Fi encontrada.')),
        );
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => scanningWifi = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Não foi possível buscar as redes: $error')),
      );
    }
  }

  Future<void> _saveEsp32Network() async {
    if (selectedWifi.trim().isEmpty) return;
    setState(() => scanningWifi = true);
    try {
      await esp32Service.configureNetwork(
        baseUrl: esp32BaseUrl,
        ssid: selectedWifi,
        password: passwordController.text,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Rede salva. Aguarde 10 segundos para concluir a configuração...',
            ),
          ),
        );
      }
      await Future<void>.delayed(const Duration(seconds: 10));
      if (!mounted) return;
      setState(() {
        wifiSaved = true;
        scanningWifi = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'ESP32 conectado, horário sincronizado e pronto para uso.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        scanningWifi = false;
        wifiSaved = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'O ESP32 não conseguiu conectar à rede. Verifique a senha e tente novamente.',
          ),
        ),
      );
    }
  }

  Future<void> nextStep() async {
    if (step == 0) {
      final hasName =
          popularController.text.trim().isNotEmpty ||
          scientificController.text.trim().isNotEmpty;
      if ((photoMode && selectedPlantImage == null) ||
          (!photoMode && !hasName)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Informe um nome ou selecione uma foto antes de avançar.',
            ),
          ),
        );
        return;
      }
      setState(() => step = 1);
      return;
    }
    if (step == 1) {
      unawaited(_requestAiSuggestion());
      return;
    }
    if (widget.skipEspSetup && step == 2) {
      setState(() => finishingSetup = true);
      try {
        await widget.onConfigurationSaved(configuration);
        widget.onFrequencySaved(frequencyDays.toString());
        await widget.onPlantCreated(plantName);
      } finally {
        if (mounted) setState(() => finishingSetup = false);
      }
    } else if (!widget.skipEspSetup && step == 2) {
      setState(() => step++);
    } else {
      if (!wifiSaved) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Salve a rede Wi-Fi antes de concluir a configuração.',
            ),
          ),
        );
        return;
      }
      setState(() => finishingSetup = true);
      try {
        await widget.onConfigurationSaved(configuration);
        widget.onFrequencySaved(frequencyDays.toString());
        await widget.onPlantCreated(plantName);
      } finally {
        if (mounted) setState(() => finishingSetup = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final lastStep = widget.skipEspSetup ? 2 : 3;
    final titles = [
      'Escolha sua planta',
      'Tamanho do vaso',
      'Cuidados da planta',
      'Conecte o ESP',
    ];
    final descriptions = [
      'Identifique a planta por foto ou informe seus nomes.',
      'Informe o tamanho do vaso para personalizar a análise da IA.',
      'Aceite a sugestão da IA ou personalize os parâmetros.',
      'Configure a rede e pareie o dispositivo antes de continuar.',
    ];
    final stepContent = step == 0
        ? _buildSelectionContent()
        : step == 1
        ? _buildPotSizeContent()
        : step == 2
        ? _buildPlantParameters()
        : _buildEspSetupV2();
    return Scaffold(
      backgroundColor: _background,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 30, 24, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  IconButton(
                    onPressed: aiAnalyzing
                        ? null
                        : step == 0
                        ? (widget.onCancel ??
                              () => Supabase.instance.client.auth.signOut())
                        : () => setState(() => step--),
                    icon: const Icon(Icons.arrow_back_rounded, color: _green),
                  ),
                  const Spacer(),
                  Text(
                    'Etapa ${step + 1} de ${lastStep + 1}',
                    style: const TextStyle(
                      color: _green,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  for (var index = 0; index <= lastStep; index++)
                    Expanded(
                      child: Container(
                        margin: EdgeInsets.only(
                          right: index == lastStep ? 0 : 6,
                        ),
                        height: 6,
                        decoration: BoxDecoration(
                          color: index <= step ? _green : Colors.black12,
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 28),
              Text(
                titles[step],
                style: Theme.of(context).textTheme.headlineMedium
                    ?.copyWith(color: _greenDark, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              Text(
                descriptions[step],
                style: const TextStyle(
                  color: Colors.black54,
                  fontSize: 16,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 26),
              stepContent,
              const SizedBox(height: 30),
              SizedBox(
                width: double.infinity,
                height: 54,
                child: FilledButton.icon(
                  onPressed:
                      aiAnalyzing ||
                          finishingSetup ||
                          (!widget.skipEspSetup &&
                              step == lastStep &&
                              !wifiSaved)
                      ? null
                      : nextStep,
                  icon: Icon(
                    step == lastStep
                        ? Icons.check_rounded
                        : Icons.arrow_forward_rounded,
                  ),
                  label: Text(
                    step == lastStep
                        ? (finishingSetup
                              ? 'Salvando...'
                              : widget.skipEspSetup
                              ? 'Salvar alteração'
                              : 'Concluir configuração')
                        : 'Continuar',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAiAnalysisLoading() => const Center(
    child: Padding(
      padding: EdgeInsets.symmetric(vertical: 80),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          CircularProgressIndicator(color: _green),
          SizedBox(height: 20),
          Text(
            'A IA está analisando sua planta...',
            textAlign: TextAlign.center,
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          SizedBox(height: 8),
          Text(
            'Isso pode levar alguns segundos.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.black54),
          ),
        ],
      ),
    ),
  );

  Widget _buildPotSizeContent() => aiAnalyzing
      ? _buildAiAnalysisLoading()
      : _WizardCard(
          icon: Icons.local_florist_outlined,
          title: 'Tamanho do vaso',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Essa informação será usada somente pela IA para ajustar a recomendação de irrigação.',
                style: TextStyle(color: Colors.black54),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: potSize,
                decoration: const InputDecoration(
                  labelText: 'Selecione o tamanho do vaso',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(value: 'small', child: Text('Pequeno')),
                  DropdownMenuItem(value: 'medium', child: Text('Médio')),
                  DropdownMenuItem(value: 'large', child: Text('Grande')),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => potSize = value);
                },
              ),
            ],
          ),
        );

  Widget _buildSelectionContent() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Expanded(
            child: _ChoiceButton(
              label: 'Enviar foto',
              icon: Icons.camera_alt_outlined,
              selected: photoMode,
              onTap: () => setState(() => photoMode = true),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _ChoiceButton(
              label: 'Buscar nome',
              icon: Icons.search_rounded,
              selected: !photoMode,
              onTap: _selectPlantByName,
            ),
          ),
        ],
      ),
      const SizedBox(height: 20),
      if (photoMode)
        InkWell(
          onTap: selectingPlantImage ? null : _pickPlantImage,
          borderRadius: BorderRadius.circular(24),
          child: Container(
            height: 210,
            width: double.infinity,
            decoration: BoxDecoration(
              color: _mint,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: _green.withValues(alpha: .2)),
            ),
            child: selectingPlantImage
                ? const Center(child: CircularProgressIndicator(color: _green))
                : selectedPlantImage == null
                ? const Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.add_a_photo_outlined, color: _green, size: 50),
                      SizedBox(height: 12),
                      Text(
                        'Toque para tirar ou escolher uma foto',
                        style: TextStyle(
                          color: _green,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  )
                : ClipRRect(
                    borderRadius: BorderRadius.circular(24),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Image.file(
                          key: ValueKey(
                            'plant-image-$plantImageRevision-${selectedPlantImage!.path}',
                          ),
                          File(selectedPlantImage!.path),
                          fit: BoxFit.cover,
                        ),
                        Align(
                          alignment: Alignment.bottomCenter,
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            color: Colors.black54,
                            child: const Text(
                              'Foto pronta para identificação',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Colors.white),
                            ),
                          ),
                        ),
                        Positioned(
                          top: 4,
                          right: 4,
                          child: IconButton(
                            onPressed: () => setState(() {
                              selectedPlantImage = null;
                            }),
                            tooltip: 'Excluir foto',
                            style: IconButton.styleFrom(
                              backgroundColor: Colors.transparent,
                              foregroundColor: Colors.white,
                            ),
                            icon: const Icon(Icons.delete_outline),
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
        ),
      if (!photoMode) ...[
        _TextField(
          label: 'Nome popular',
          hint: 'Ex.: Manjericão',
          controller: popularController,
        ),
        const SizedBox(height: 14),
        _TextField(
          label: 'Nome científico',
          hint: 'Ex.: Ocimum basilicum',
          controller: scientificController,
        ),
      ],
    ],
  );

  Widget _buildAiSuggestionCard() {
    final suggestion = aiSuggestion!;
    final scheduleSummary = suggestion.scheduleTimes
        .map(
          (item) =>
              '${item.timeOfDay} - ${item.durationSeconds ?? 30}s - ${item.valve == 'valve_1' ? 'Nebulização' : 'Inundação'}',
        )
        .join('\n');
    return _WizardCard(
      icon: Icons.auto_awesome,
      headerAction: IconButton(
        tooltip: isEditingIntelligent
            ? 'Concluir edição da sugestão'
            : 'Editar sugestão da IA',
        onPressed: () =>
            setState(() => isEditingIntelligent = !isEditingIntelligent),
        icon: Icon(
          isEditingIntelligent ? Icons.check_rounded : Icons.edit_outlined,
          color: _green,
        ),
      ),
      title: 'Sugestão da IA',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (selectedPlantImage != null) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Image.file(
                File(selectedPlantImage!.path),
                height: 150,
                width: double.infinity,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(height: 12),
          ],
          Text(
            suggestion.popularName,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
          ),
          if (suggestion.scientificName.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              suggestion.scientificName,
              style: const TextStyle(fontStyle: FontStyle.italic),
            ),
          ],
          const SizedBox(height: 10),
          Text(
            suggestion.explanation,
            style: const TextStyle(color: Colors.black54),
          ),
          const SizedBox(height: 10),
          Text('Luminosidade ideal: ${suggestion.lightIdeal.round()}%'),
          Text('Intervalo: a cada ${suggestion.frequencyDays} dia(s)'),
          Text('Horários:\n$scheduleSummary'),
          const SizedBox(height: 8),
          Text(
            'Confiança da identificação: ${(suggestion.confidence * 100).round()}%',
            style: const TextStyle(color: Colors.black54, fontSize: 12),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Aceitar recomendação da IA'),
            subtitle: const Text(
              'Desative para editar os valores ou escolher Manual/Programado.',
            ),
            value: aiSuggestionAccepted,
            onChanged: (value) => setState(() {
              aiSuggestionAccepted = value;
              if (value) irrigationMode = 'Inteligente';
              if (!value && irrigationMode == 'Inteligente') {
                irrigationMode = 'Programado';
              }
            }),
          ),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: aiAnalyzing ? null : _requestAiSuggestion,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Analisar novamente'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPlantParameters() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (aiSuggestion != null) _buildAiSuggestionCard(),
      if (aiSuggestion != null &&
          (!aiSuggestionAccepted || isEditingIntelligent)) ...[
        const SizedBox(height: 14),
        _buildManualParametersV2(),
      ],
      if (aiSuggestion == null && !aiSuggestionAccepted) ...[
        _buildManualParametersV2(),
      ] else if (aiSuggestion == null) ...[
        _WizardCard(
          icon: Icons.auto_awesome,
          title: 'Sugestão da IA',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Manjericão • luz indireta intensa',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              const Text(
                'Inundação por 30 segundos quando o solo estiver abaixo de 35%.',
                style: TextStyle(color: Colors.black54),
              ),
              const SizedBox(height: 6),
              Text(
                'Frequência sugerida: a cada $frequencyDays dia(s), '
                '$wateringFrequency rega(s) por dia.',
                style: const TextStyle(color: Colors.black54),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Aceitar recomendação'),
                value: aiSuggestionAccepted,
                onChanged: (value) => setState(() {
                  aiSuggestionAccepted = value;
                  if (!value && irrigationMode == 'Inteligente') {
                    irrigationMode = 'Programado';
                  }
                }),
              ),
            ],
          ),
        ),
        if (!aiSuggestionAccepted) ...[
          const SizedBox(height: 14),
          _WizardCard(
            icon: Icons.water_drop_outlined,
            title: 'Modo de irrigação',
            child: DropdownButtonFormField<String>(
              initialValue: irrigationMode,
              decoration: const InputDecoration(border: OutlineInputBorder()),
              items: const [
                DropdownMenuItem(value: 'Manual', child: Text('Manual')),
                DropdownMenuItem(
                  value: 'Programado',
                  child: Text('Programado'),
                ),
                DropdownMenuItem(
                  value: 'Inteligente',
                  child: Text('Inteligente'),
                ),
              ],
              onChanged: (value) =>
                  setState(() => irrigationMode = value ?? irrigationMode),
            ),
          ),
          const SizedBox(height: 14),
          _WizardCard(
            icon: Icons.wb_sunny_outlined,
            title: 'Quantidade de luz ideal',
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Luminosidade'),
                    Text(
                      '${light.round()}%',
                      style: const TextStyle(
                        color: _green,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
                Slider(
                  value: light,
                  min: 0,
                  max: 100,
                  activeColor: _green,
                  onChanged: (value) => setState(() => light = value),
                ),
              ],
            ),
          ),
        ],
      ],
    ],
  );

  // Mantido como uma alternativa interna para edição manual dos cuidados.
  // ignore: unused_element
  Widget _buildManualParameters() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _WizardCard(
        icon: Icons.tune_rounded,
        title: 'Personalizar cuidados',
        child: Column(
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Utilizar sugestão da IA'),
              subtitle: const Text(
                'Ative para voltar às configurações sugeridas.',
              ),
              value: aiSuggestionAccepted,
              onChanged: (value) =>
                  setState(() => aiSuggestionAccepted = value),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: irrigationMode,
              decoration: const InputDecoration(
                labelText: 'Modo de irrigação',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(value: 'Manual', child: Text('Manual')),
                DropdownMenuItem(
                  value: 'Programado',
                  child: Text('Programado'),
                ),
                DropdownMenuItem(
                  value: 'Inteligente',
                  child: Text('Inteligente'),
                ),
              ],
              onChanged: (value) =>
                  setState(() => irrigationMode = value ?? irrigationMode),
            ),
            const SizedBox(height: 14),
            _TextField(
              label: 'Horário da rega',
              hint: 'Ex.: 08:00',
              controller: wateringTimeController,
            ),
            const SizedBox(height: 14),
            DropdownButtonFormField<String>(
              initialValue: _validFinishMode(irrigationTarget),
              decoration: const InputDecoration(
                labelText: 'A irrigação termina por',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(
                  value: 'Duração',
                  child: Text('Duração definida'),
                ),
                DropdownMenuItem(
                  value: 'Umidade',
                  child: Text('Até atingir a umidade do solo'),
                ),
              ],
              onChanged: (value) =>
                  setState(() => irrigationTarget = value ?? irrigationTarget),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Irrigações por dia: $wateringFrequency',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton(
                  onPressed: wateringFrequency <= 1
                      ? null
                      : () => setState(() => wateringFrequency--),
                  icon: const Icon(Icons.remove_circle_outline),
                ),
                IconButton(
                  onPressed: () => setState(() => wateringFrequency++),
                  icon: const Icon(Icons.add_circle_outline),
                ),
              ],
            ),
            if (irrigationTarget == 'Duração') ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Duração de cada irrigação'),
                  Text(
                    '${irrigationDuration.round()} s',
                    style: const TextStyle(
                      color: _green,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
              Slider(
                value: irrigationDuration,
                min: 5,
                max: 300,
                divisions: 59,
                activeColor: _green,
                onChanged: (value) =>
                    setState(() => irrigationDuration = value),
              ),
            ] else ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Umidade alvo do solo'),
                  Text(
                    '${soilTrigger.round()}%',
                    style: const TextStyle(
                      color: _green,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
              Slider(
                value: soilTrigger,
                min: 20,
                max: 90,
                divisions: 70,
                activeColor: _green,
                onChanged: (value) => setState(() => soilTrigger = value),
              ),
            ],
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Luz necessária'),
                Text(
                  '${light.round()}%',
                  style: const TextStyle(
                    color: _green,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
            Slider(
              value: light,
              min: 0,
              max: 100,
              activeColor: _green,
              onChanged: (value) => setState(() => light = value),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Gatilho: irrigar abaixo de'),
                Text(
                  '${soilTrigger.round()}%',
                  style: const TextStyle(
                    color: _green,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
            Slider(
              value: soilTrigger,
              min: 10,
              max: 80,
              divisions: 70,
              activeColor: _green,
              onChanged: (value) => setState(() => soilTrigger = value),
            ),
          ],
        ),
      ),
    ],
  );

  Widget _buildManualParametersV2() {
    final editingAiSuggestion = aiSuggestion != null && isEditingIntelligent;
    final details = switch (irrigationMode) {
      'Manual' => _buildManualSafetySetup(),
      _ => _buildProgrammedEditorContent(),
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _WizardCard(
          icon: Icons.water_drop_outlined,
          title: 'Modelo de irrigação',
          child: Column(
            children: [
              if (!editingAiSuggestion)
                DropdownButtonFormField<String>(
                  initialValue: irrigationMode,
                  decoration: const InputDecoration(
                    labelText: 'Modo de irrigação',
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'Manual', child: Text('Manual')),
                    DropdownMenuItem(
                      value: 'Programado',
                      child: Text('Programado'),
                    ),
                    DropdownMenuItem(
                      value: 'Inteligente',
                      child: Text('Inteligente'),
                    ),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    setState(() {
                      irrigationMode = value;
                      aiSuggestionAccepted = value == 'Inteligente';
                      final configuration = value == 'Inteligente'
                          ? widget.initialIntelligentConfiguration
                          : widget.initialProgrammedConfiguration;
                      if (configuration != null) {
                        _applyModeConfiguration(configuration);
                      }
                    });
                  },
                ),
              if (irrigationMode != 'Manual') ...[
                const SizedBox(height: 14),
                _ValveVerticalSummary(valve2Mode: valve2Mode),
                const SizedBox(height: 14),
                details,
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        _buildSetupLightCard(),
      ],
    );
  }

  Widget _buildSetupLightCard() => _WizardCard(
    icon: Icons.wb_sunny_outlined,
    title: 'Quantidade de luz ideal',
    child: Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Luminosidade'),
            Text(
              '${light.round()}%',
              style: const TextStyle(
                color: _green,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
        Slider(
          value: light,
          min: 0,
          max: 100,
          activeColor: _green,
          onChanged: (value) => setState(() => light = value),
        ),
      ],
    ),
  );

  Widget _buildManualSafetySetup() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text(
        'Segurança da irrigação manual',
        style: TextStyle(fontWeight: FontWeight.w700),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Desativação automática'),
        subtitle: Text(
          manualAutomaticStop
              ? 'A válvula será fechada ao fim do tempo escolhido.'
              : 'Usa um tempo máximo de segurança caso o app seja fechado.',
        ),
        value: manualAutomaticStop,
        onChanged: (value) {
          setState(() => manualAutomaticStop = value);
        },
      ),
      _NumericDurationField(
        key: ValueKey(
          manualAutomaticStop ? 'manual-automatic' : 'manual-safety',
        ),
        value: manualAutomaticStop ? manualDuration : manualSafetyTime,
        onChanged: (value) {
          setState(() {
            if (manualAutomaticStop) {
              manualDuration = value;
            } else {
              manualSafetyTime = value;
            }
          });
        },
      ),
      if (!manualAutomaticStop)
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text(
            'Ao atingir esse tempo, a bomba será desligada e uma notificação será gerada.',
            style: TextStyle(color: Colors.black54, fontSize: 12),
          ),
        ),
    ],
  );

  Widget _buildProgrammedEditorContent() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _buildSetupFrequencySelector(),
      const SizedBox(height: 12),
      Text(
        'Quantidade de vezes ao dia: ${scheduleTimes.length}',
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 10),
      ...List.generate(
        scheduleTimes.length,
        (index) => _buildScheduleRow(index),
      ),
      if (scheduleTimes.length < 6)
        TextButton.icon(
          onPressed: () => setState(() {
            scheduleTimes.add(_nextSetupTime());
            scheduleDurations.add(30);
            scheduleValves.add('valve_2');
            scheduleFinishModes.add('duration');
            scheduleSoilTriggers.add(35);
            scheduleSoilTargets.add(50);
          }),
          icon: const Icon(Icons.add),
          label: const Text('Adicionar horário'),
        ),
      const Divider(height: 24),
      if (!(aiSuggestion != null && isEditingIntelligent))
        DropdownButtonFormField<String>(
          initialValue: _validFinishMode(irrigationTarget),
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'A irrigação termina por',
            border: OutlineInputBorder(),
          ),
          items: const [
            DropdownMenuItem(
              value: 'Duração',
              child: Text(
                'Duração individual por horário',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            DropdownMenuItem(
              value: 'Umidade',
              child: Text(
                'Até atingir a umidade do solo',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
          onChanged: (value) =>
              setState(() => irrigationTarget = value ?? irrigationTarget),
        ),
      if (!(aiSuggestion != null && isEditingIntelligent) &&
          irrigationTarget == 'Umidade') ...[
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Iniciar irrigação abaixo de'),
            Text(
              'Abaixo de ${soilTrigger.round()}%',
              style: const TextStyle(
                color: _green,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
        Slider(
          value: soilTrigger,
          min: 10,
          max: 80,
          divisions: 70,
          activeColor: _green,
          onChanged: (value) => setState(() => soilTrigger = value),
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Finalizar ao atingir'),
            Text(
              '${targetSoilMoisture.round()}%',
              style: const TextStyle(
                color: _green,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
        Slider(
          value: targetSoilMoisture,
          min: 20,
          max: 95,
          divisions: 75,
          activeColor: _green,
          onChanged: (value) => setState(() => targetSoilMoisture = value),
        ),
      ],
    ],
  );

  Widget _buildScheduleRow(int index) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              'Rega ${index + 1}',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            const Spacer(),
            OutlinedButton.icon(
              onPressed: () => _selectScheduleTime(index),
              icon: const Icon(Icons.access_time, size: 18),
              label: Text(scheduleTimes[index]),
            ),
            if (scheduleTimes.length > 1)
              IconButton(
                onPressed: () => setState(() {
                  scheduleTimes.removeAt(index);
                  scheduleDurations.removeAt(index);
                  scheduleValves.removeAt(index);
                  scheduleFinishModes.removeAt(index);
                  scheduleSoilTriggers.removeAt(index);
                  scheduleSoilTargets.removeAt(index);
                }),
                icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
              ),
          ],
        ),
        if (scheduleFinishModes[index] == 'duration')
          _NumericDurationField(
            value: scheduleDurations[index],
            onChanged: (value) =>
                setState(() => scheduleDurations[index] = value),
          ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          initialValue: _validValve(scheduleValves[index]),
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Válvula utilizada nesta rega',
            border: OutlineInputBorder(),
          ),
          items: [
            const DropdownMenuItem(
              value: 'valve_1',
              child: Text(
                'Válvula 1 — Nebulização',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            DropdownMenuItem(
              value: 'valve_2',
              child: Text(
                'Válvula 2 — $valve2Mode',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
          onChanged: (value) {
            if (value == null) return;
            setState(() => scheduleValves[index] = value);
          },
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          initialValue: scheduleFinishModes[index],
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Finalizar este horário por',
            border: OutlineInputBorder(),
          ),
          items: const [
            DropdownMenuItem(value: 'duration', child: Text('Duração')),
            DropdownMenuItem(
              value: 'soil_humidity',
              child: Text('Umidade do solo'),
            ),
          ],
          onChanged: (value) {
            if (value == null) return;
            setState(() => scheduleFinishModes[index] = value);
          },
        ),
        if (scheduleFinishModes[index] == 'soil_humidity') ...[
          const SizedBox(height: 8),
          _NumericDurationField(
            value: scheduleDurations[index],
            labelText: 'Tempo máximo de segurança (segundos)',
            onChanged: (value) =>
                setState(() => scheduleDurations[index] = value),
          ),
          const SizedBox(height: 8),
          Text('Iniciar abaixo de ${scheduleSoilTriggers[index].round()}%'),
          Slider(
            value: scheduleSoilTriggers[index],
            min: 10,
            max: 80,
            divisions: 70,
            activeColor: _green,
            onChanged: (value) =>
                setState(() => scheduleSoilTriggers[index] = value),
          ),
          Text('Finalizar ao atingir ${scheduleSoilTargets[index].round()}%'),
          Slider(
            value: scheduleSoilTargets[index],
            min: 20,
            max: 95,
            divisions: 75,
            activeColor: _green,
            onChanged: (value) =>
                setState(() => scheduleSoilTargets[index] = value),
          ),
        ],
      ],
    ),
  );

  String _validValve(String value) =>
      value == 'valve_1' || value == 'valve_2' ? value : 'valve_2';

  Future<void> _selectScheduleTime(int index) async {
    final parts = scheduleTimes[index].split(':');
    final selected = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: int.parse(parts[0]),
        minute: int.parse(parts[1]),
      ),
    );
    if (selected == null) return;
    setState(
      () => scheduleTimes[index] =
          '${selected.hour.toString().padLeft(2, '0')}:${selected.minute.toString().padLeft(2, '0')}',
    );
  }

  // ignore: unused_element
  Widget _buildIntelligentEditorContent() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _buildSetupFrequencySelector(),
      const SizedBox(height: 12),
      _buildSetupDailyWateringsSelector(),
      const SizedBox(height: 10),
      ...List.generate(
        scheduleTimes.length,
        (index) => _buildScheduleRow(index),
      ),
      const SizedBox(height: 14),
      const Text(
        'A IA sugeriu irrigação por gotejamento.',
        style: TextStyle(fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 6),
      const Text(
        'Você pode ajustar os valores antes de salvar.',
        style: TextStyle(color: Colors.black54),
      ),
      const SizedBox(height: 16),
      DropdownButtonFormField<String>(
        initialValue: _validFinishMode(irrigationTarget),
        decoration: const InputDecoration(
          labelText: 'Finalizar irrigação por',
          border: OutlineInputBorder(),
        ),
        items: const [
          DropdownMenuItem(value: 'Duração', child: Text('Duração')),
          DropdownMenuItem(value: 'Umidade', child: Text('Umidade do solo')),
        ],
        onChanged: (value) =>
            setState(() => irrigationTarget = value ?? irrigationTarget),
      ),
      const SizedBox(height: 14),
      if (irrigationTarget == 'Duração')
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Duração sugerida'),
            Text(
              '${irrigationDuration.round()} segundos',
              style: const TextStyle(
                color: _green,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      if (irrigationTarget == 'Duração')
        _NumericDurationField(
          value: irrigationDuration,
          onChanged: (value) => setState(() => irrigationDuration = value),
        ),
      if (irrigationTarget == 'Umidade')
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Iniciar irrigação abaixo de'),
            Text(
              'Abaixo de ${soilTrigger.round()}%',
              style: const TextStyle(
                color: _green,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      if (irrigationTarget == 'Umidade')
        Slider(
          value: soilTrigger,
          min: 10,
          max: 80,
          divisions: 70,
          activeColor: _green,
          onChanged: (value) => setState(() => soilTrigger = value),
        ),
      if (irrigationTarget == 'Umidade') ...[
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Finalizar ao atingir'),
            Text(
              '${targetSoilMoisture.round()}%',
              style: const TextStyle(
                color: _green,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
        Slider(
          value: targetSoilMoisture,
          min: 20,
          max: 95,
          divisions: 75,
          activeColor: _green,
          onChanged: (value) => setState(() => targetSoilMoisture = value),
        ),
      ],
    ],
  );

  Widget _buildSetupFrequencySelector() => TextFormField(
    keyboardType: TextInputType.number,
    initialValue: frequencyDays.toString(),
    decoration: const InputDecoration(
      labelText: 'Intervalo entre regas',
      prefixText: 'A cada ',
      suffixText: ' dia(s)',
      border: OutlineInputBorder(),
    ),
    autovalidateMode: AutovalidateMode.onUserInteraction,
    validator: (text) {
      final parsed = int.tryParse(text?.trim() ?? '');
      return parsed == null || parsed <= 0 ? 'Informe pelo menos 1 dia' : null;
    },
    onChanged: (value) {
      final parsed = int.tryParse(value);
      if (parsed != null) {
        setState(() => frequencyDays = parsed.clamp(1, 30));
      }
    },
  );

  Widget _buildSetupDailyWateringsSelector() => Row(
    children: [
      Expanded(
        child: Text(
          'Regas por dia: $wateringFrequency',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      IconButton(
        onPressed: wateringFrequency <= 1
            ? null
            : () => _changeSetupWateringCount(wateringFrequency - 1),
        icon: const Icon(Icons.remove_circle_outline),
      ),
      IconButton(
        onPressed: wateringFrequency >= 6
            ? null
            : () => _changeSetupWateringCount(wateringFrequency + 1),
        icon: const Icon(Icons.add_circle_outline),
      ),
    ],
  );

  void _changeSetupWateringCount(int count) {
    setState(() {
      wateringFrequency = count.clamp(1, 6);
      while (scheduleTimes.length < wateringFrequency) {
        scheduleTimes.add(_nextSetupTime());
        scheduleDurations.add(30);
        scheduleValves.add('valve_2');
        scheduleFinishModes.add('duration');
        scheduleSoilTriggers.add(35);
        scheduleSoilTargets.add(50);
      }
      while (scheduleTimes.length > wateringFrequency) {
        scheduleTimes.removeLast();
        scheduleDurations.removeLast();
        scheduleValves.removeLast();
        scheduleFinishModes.removeLast();
        scheduleSoilTriggers.removeLast();
        scheduleSoilTargets.removeLast();
      }
    });
  }

  String _nextSetupTime() {
    final hour = (12 + scheduleTimes.length) % 24;
    return '${hour.toString().padLeft(2, '0')}:00';
  }

  Widget _buildEspSetupV2() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _WizardCard(
        icon: Icons.phone_android_rounded,
        title: 'Passo 1 — Abra as redes Wi-Fi',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Abra as configurações de Wi-Fi do celular para encontrar o ponto de acesso temporário do ESP32.',
              style: TextStyle(color: Colors.black54, height: 1.35),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () async {
                await esp32Service.openWifiSettings();
                if (!mounted) return;
                setState(() => wifiSettingsOpened = true);
              },
              icon: const Icon(Icons.wifi_rounded),
              label: Text(
                wifiSettingsOpened
                    ? 'Configurações de Wi-Fi abertas'
                    : 'Abrir configurações de Wi-Fi',
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      _WizardCard(
        icon: Icons.router_rounded,
        title: 'Passo 2 — Conecte ao ESP32',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Nas redes disponíveis, selecione o ponto de acesso criado pelo dispositivo:',
              style: TextStyle(color: Colors.black54, height: 1.35),
            ),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _mint,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Text(
                'Irrigacao_Setup_XXXX',
                style: TextStyle(color: _green, fontWeight: FontWeight.w800),
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: wifiSettingsOpened
                  ? (checkingEsp32 ? null : _connectToEsp32)
                  : null,
              icon: Icon(
                checkingEsp32
                    ? Icons.sync
                    : espAccessPointConnected
                    ? Icons.check_circle
                    : Icons.link_rounded,
              ),
              label: Text(
                checkingEsp32
                    ? 'Procurando ESP32...'
                    : espAccessPointConnected
                    ? 'ESP32 conectado'
                    : 'Confirmar conexão com o ESP32',
              ),
            ),
          ],
        ),
      ),
      if (espAccessPointConnected) ...[
        const SizedBox(height: 14),
        _WizardCard(
          icon: Icons.wifi_rounded,
          title: 'Passo 3 — Escolha a rede residencial',
          child: Column(
            children: [
              DropdownButtonFormField<String>(
                initialValue: selectedWifi,
                decoration: const InputDecoration(
                  labelText: 'Rede Wi-Fi do ESP32',
                  border: OutlineInputBorder(),
                ),
                items: scannedWifiNetworks.isEmpty
                    ? const [
                        DropdownMenuItem(
                          value: 'Minha Casa 2.4G',
                          child: Text('Busque as redes disponíveis'),
                        ),
                      ]
                    : [
                        for (final network in scannedWifiNetworks)
                          DropdownMenuItem(
                            value: network.ssid,
                            child: Text(network.ssid),
                          ),
                      ],
                onChanged: (value) => setState(() {
                  selectedWifi = value ?? selectedWifi;
                  wifiSaved = false;
                }),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: scanningWifi ? null : _scanEsp32Networks,
                  icon: const Icon(Icons.refresh),
                  label: Text(
                    scanningWifi
                        ? 'Buscando redes...'
                        : 'Buscar redes próximas',
                  ),
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: passwordController,
                obscureText: !showWifiPassword,
                decoration: InputDecoration(
                  labelText: 'Senha da rede',
                  hintText: 'Digite a senha do Wi-Fi',
                  border: const OutlineInputBorder(),
                  suffixIcon: IconButton(
                    tooltip: showWifiPassword
                        ? 'Ocultar senha'
                        : 'Mostrar senha',
                    onPressed: () =>
                        setState(() => showWifiPassword = !showWifiPassword),
                    icon: Icon(
                      showWifiPassword
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: scanningWifi ? null : _saveEsp32Network,
                  icon: Icon(wifiSaved ? Icons.check : Icons.save_outlined),
                  label: Text(
                    wifiSaved ? 'Configuração salva' : 'Salvar rede no ESP32',
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    ],
  );

  // Mantido como referência da primeira versão visual.
  // ignore: unused_element
  Widget _buildEspSetup() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _WizardCard(
        icon: Icons.wifi_rounded,
        title: 'Rede Wi-Fi do ESP32',
        child: Column(
          children: [
            _TextField(
              label: 'Nome da rede',
              hint: 'Ex.: Minha Casa 2.4G',
              controller: wifiController,
            ),
            const SizedBox(height: 14),
            _TextField(
              label: 'Senha da rede',
              hint: 'Digite a senha do Wi-Fi',
              controller: passwordController,
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      _WizardCard(
        icon: Icons.link_rounded,
        title: 'Pareamento',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              paired
                  ? 'ESP32 conectado e pronto para uso.'
                  : 'Aproxime o ESP32 e inicie o pareamento.',
              style: const TextStyle(color: Colors.black54),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => setState(() => paired = true),
              icon: Icon(paired ? Icons.check : Icons.bluetooth_searching),
              label: Text(
                paired ? 'Dispositivo pareado' : 'Parear dispositivo',
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

class _ValveDescription extends StatelessWidget {
  const _ValveDescription({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      const Icon(Icons.water_drop_outlined, color: _green, size: 20),
      const SizedBox(width: 8),
      Text('$label: ', style: const TextStyle(fontWeight: FontWeight.w700)),
      Text(
        value,
        style: const TextStyle(color: _green, fontWeight: FontWeight.w800),
      ),
    ],
  );
}

class _WizardCard extends StatelessWidget {
  const _WizardCard({
    required this.icon,
    required this.title,
    required this.child,
    this.headerAction,
  });
  final IconData icon;
  final String title;
  final Widget child;
  final Widget? headerAction;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      boxShadow: const [
        BoxShadow(
          color: Color(0x0A000000),
          blurRadius: 8,
          offset: Offset(0, 3),
        ),
      ],
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, color: _green),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  color: _greenDark,
                  fontWeight: FontWeight.w800,
                  fontSize: 16,
                ),
              ),
            ),
            ...headerAction == null ? <Widget>[] : <Widget>[headerAction!],
          ],
        ),
        const SizedBox(height: 14),
        child,
      ],
    ),
  );
}

class PlantSetupScreen extends StatefulWidget {
  const PlantSetupScreen({required this.onPlantCreated, super.key});
  final ValueChanged<String> onPlantCreated;

  @override
  State<PlantSetupScreen> createState() => _PlantSetupScreenState();
}

class _PlantSetupScreenState extends State<PlantSetupScreen> {
  final popularController = TextEditingController();
  final scientificController = TextEditingController();
  bool photoMode = true;

  @override
  void dispose() {
    popularController.dispose();
    scientificController.dispose();
    super.dispose();
  }

  void createPlant() {
    if (!photoMode && popularController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Informe pelo menos o nome popular da planta.'),
        ),
      );
      return;
    }
    final name = photoMode ? 'Minha planta' : popularController.text.trim();
    widget.onPlantCreated(name);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _background,
    body: SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 42, 24, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.spa_rounded, color: _green, size: 42),
            const SizedBox(height: 24),
            Text(
              'Vamos começar sua\nhorta inteligente',
              style: Theme.of(context).textTheme.headlineMedium
                  ?.copyWith(color: _greenDark, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 12),
            Text(
              'Cadastre sua primeira planta para acompanhar a umidade, temperatura e as próximas irrigações.',
              style: Theme.of(context).textTheme.bodyLarge
                  ?.copyWith(color: Colors.black54, height: 1.45),
            ),
            const SizedBox(height: 32),
            Row(
              children: [
                Expanded(
                  child: _ChoiceButton(
                    label: 'Adicionar por foto',
                    icon: Icons.camera_alt_outlined,
                    selected: photoMode,
                    onTap: () => setState(() => photoMode = true),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _ChoiceButton(
                    label: 'Adicionar manualmente',
                    icon: Icons.edit_outlined,
                    selected: !photoMode,
                    onTap: () => setState(() => photoMode = false),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            if (photoMode) ...[
              Container(
                height: 230,
                width: double.infinity,
                decoration: BoxDecoration(
                  color: _mint,
                  borderRadius: BorderRadius.circular(28),
                  border: Border.all(color: _green.withValues(alpha: .18)),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(28),
                  onTap: () => ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'A seleção de foto será conectada na próxima etapa.',
                      ),
                    ),
                  ),
                  child: const Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.add_a_photo_outlined, color: _green, size: 52),
                      SizedBox(height: 12),
                      Text(
                        'Toque para escolher uma foto',
                        style: TextStyle(
                          color: _green,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      SizedBox(height: 6),
                      Text(
                        'Usaremos a imagem para identificar sua planta',
                        style: TextStyle(color: Colors.black54),
                      ),
                    ],
                  ),
                ),
              ),
            ] else ...[
              _TextField(
                label: 'Nome popular',
                hint: 'Ex.: Manjericão',
                controller: popularController,
              ),
              const SizedBox(height: 16),
              _TextField(
                label: 'Nome científico (opcional)',
                hint: 'Ex.: Ocimum basilicum',
                controller: scientificController,
              ),
            ],
            const SizedBox(height: 32),
            SizedBox(
              width: double.infinity,
              height: 56,
              child: FilledButton.icon(
                onPressed: createPlant,
                icon: const Icon(Icons.arrow_forward_rounded),
                label: const Text('Continuar'),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _ChoiceButton extends StatelessWidget {
  const _ChoiceButton({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(16),
    child: AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      decoration: BoxDecoration(
        color: selected ? _green : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: selected ? _green : Colors.black12),
      ),
      child: Column(
        children: [
          Icon(icon, color: selected ? Colors.white : _green),
          const SizedBox(height: 8),
          Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: selected ? Colors.white : _greenDark,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    ),
  );
}

class _TextField extends StatelessWidget {
  const _TextField({
    required this.label,
    required this.hint,
    required this.controller,
  });
  final String label;
  final String hint;
  final TextEditingController controller;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    decoration: InputDecoration(
      labelText: label,
      hintText: hint,
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: Colors.black12),
      ),
    ),
  );
}

class _NumericDurationField extends StatelessWidget {
  const _NumericDurationField({
    required this.value,
    required this.onChanged,
    this.onValidityChanged,
    this.labelText = 'Duração (segundos)',
    super.key,
  });
  final double value;
  final ValueChanged<double> onChanged;
  final ValueChanged<bool>? onValidityChanged;
  final String labelText;

  @override
  Widget build(BuildContext context) => TextFormField(
    initialValue: value.round().toString(),
    keyboardType: TextInputType.number,
    decoration: InputDecoration(
      labelText: labelText,
      suffixText: 's',
      border: OutlineInputBorder(),
    ),
    autovalidateMode: AutovalidateMode.onUserInteraction,
    validator: (text) {
      final parsed = double.tryParse(text?.trim() ?? '');
      if (parsed == null || parsed <= 0) {
        return 'Informe um valor maior que zero';
      }
      return null;
    },
    onChanged: (text) {
      final parsed = double.tryParse(text.trim());
      final isValid = parsed != null && parsed > 0;
      onValidityChanged?.call(isValid);
      if (isValid) onChanged(parsed.clamp(1, 3600).toDouble());
    },
  );
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.icon,
    required this.title,
    required this.value,
    this.suffix = '',
    this.wide = false,
  });
  final IconData icon;
  final String title;
  final String value;
  final String suffix;
  final bool wide;

  @override
  Widget build(BuildContext context) => Container(
    width: wide ? double.infinity : null,
    height: 104,
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      boxShadow: const [
        BoxShadow(
          color: Color(0x0A000000),
          blurRadius: 10,
          offset: Offset(0, 3),
        ),
      ],
    ),
    child: Row(
      children: [
        Container(
          width: 52,
          height: 52,
          decoration: const BoxDecoration(color: _mint, shape: BoxShape.circle),
          child: Icon(icon, color: _green, size: 29),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 3),
              RichText(
                text: TextSpan(
                  style: const TextStyle(
                    color: _green,
                    fontSize: 25,
                    fontWeight: FontWeight.w800,
                  ),
                  children: [
                    TextSpan(text: value),
                    TextSpan(
                      text: suffix,
                      style: const TextStyle(fontSize: 14),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _SystemWarningCard extends StatelessWidget {
  const _SystemWarningCard({required this.title, required this.message});

  final String title;
  final String message;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: const Color(0xFFFFE4E4),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: const Color(0xFFFF5A5F).withValues(alpha: .55)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(
          Icons.warning_amber_rounded,
          color: Color(0xFFD9363E),
          size: 28,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: Color(0xFFB4232A),
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                message,
                style: const TextStyle(color: Color(0xFF8E252B), height: 1.25),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _SensorWarningCard extends StatelessWidget {
  const _SensorWarningCard({
    required this.bmeSensorOk,
    required this.vemlSensorOk,
  });

  final bool bmeSensorOk;
  final bool vemlSensorOk;

  @override
  Widget build(BuildContext context) {
    final sensors = <String>[
      if (!bmeSensorOk) 'BME280 (temperatura e umidade do ar)',
      if (!vemlSensorOk) 'VEML7700 (luminosidade)',
    ];
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF4CC),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2B93B)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.sensors_off_outlined, color: Color(0xFF8A6800)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Atenção: ${sensors.join(' e ')} não está respondendo. '
              'Os campos afetados serão exibidos como --.',
              style: const TextStyle(
                color: Color(0xFF6F5600),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class MockBottomNavigation extends StatelessWidget {
  const MockBottomNavigation({
    required this.selectedIndex,
    required this.onSelected,
    super.key,
  });
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) => NavigationBar(
    height: 64,
    selectedIndex: selectedIndex,
    onDestinationSelected: onSelected,
    backgroundColor: _greenDark,
    indicatorColor: _green,
    labelTextStyle: const WidgetStatePropertyAll(
      TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12),
    ),
    destinations: const [
      NavigationDestination(
        icon: Icon(Icons.home_outlined, color: Colors.white),
        selectedIcon: Icon(Icons.home, color: Colors.white),
        label: 'Início',
      ),
      NavigationDestination(
        icon: Icon(Icons.water_drop_outlined, color: Colors.white),
        selectedIcon: Icon(Icons.water_drop, color: Colors.white),
        label: 'Controle',
      ),
      NavigationDestination(
        icon: Icon(Icons.history_outlined, color: Colors.white),
        selectedIcon: Icon(Icons.history, color: Colors.white),
        label: 'Histórico',
      ),
      NavigationDestination(
        icon: Icon(Icons.settings_outlined, color: Colors.white),
        selectedIcon: Icon(Icons.settings, color: Colors.white),
        label: 'Config',
      ),
    ],
  );
}

class HomeDashboardScreen extends StatelessWidget {
  const HomeDashboardScreen({
    required this.plantName,
    required this.plants,
    required this.irrigationMode,
    required this.valve2Mode,
    required this.onPlantSelected,
    required this.onEditName,
    required this.onAddPlant,
    super.key,
  });
  final String plantName;
  final List<String> plants;
  final String irrigationMode;
  final String valve2Mode;
  final ValueChanged<String> onPlantSelected;
  final VoidCallback onEditName;
  final VoidCallback onAddPlant;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    child: Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(24, 22, 24, 24),
          decoration: const BoxDecoration(
            color: _greenDark,
            borderRadius: BorderRadius.vertical(bottom: Radius.circular(28)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Dashboard –\n$plantName',
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  IconButton(
                    onPressed: () => showNotificationDrawer(context),
                    icon: const Icon(
                      Icons.notifications_none_rounded,
                      color: Colors.white,
                      size: 30,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Container(
                padding: const EdgeInsets.only(
                  left: 16,
                  right: 8,
                  top: 4,
                  bottom: 4,
                ),
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.white24),
                  borderRadius: BorderRadius.circular(28),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.spa_outlined,
                      color: Colors.white,
                      size: 25,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: plantName,
                          isExpanded: true,
                          dropdownColor: _greenDark,
                          icon: const Icon(
                            Icons.keyboard_arrow_down,
                            color: Colors.white,
                          ),
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                          ),
                          items: [
                            ...plants.map(
                              (name) => DropdownMenuItem(
                                value: name,
                                child: Text(
                                  name,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                            const DropdownMenuItem(
                              value: '__add__',
                              child: Text(
                                '+ Adicionar planta',
                                style: TextStyle(
                                  color: Color(0xFF7FF2B6),
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ],
                          onChanged: (value) {
                            if (value == '__add__') {
                              onAddPlant();
                            } else if (value != null) {
                              onPlantSelected(value);
                            }
                          },
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: onEditName,
                      tooltip: 'Editar nome',
                      icon: const Icon(
                        Icons.edit_outlined,
                        color: Colors.white,
                        size: 19,
                      ),
                    ),
                    const SizedBox.shrink(),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              const Row(
                children: [
                  Icon(Icons.wifi_tethering, color: Colors.white, size: 19),
                  SizedBox(width: 8),
                  Text(
                    'Monitoramento em tempo real',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              if (_showWaterAlert) ...[
                const SizedBox(height: 18),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFC247),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: const Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        color: Colors.black,
                        size: 34,
                      ),
                      SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          'Nível de água baixo no reservatório.\nReabasteça para não interromper as irrigações.',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: _MetricCard(
                      icon: Icons.water_drop_outlined,
                      title: 'Umidade do solo',
                      value: '62%',
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _MetricCard(
                      icon: Icons.thermostat_outlined,
                      title: 'Temperatura',
                      value: '24°C',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _MetricCard(
                      icon: Icons.cloud_outlined,
                      title: 'Umidade do ar',
                      value: '68%',
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _MetricCard(
                      icon: Icons.wb_sunny_outlined,
                      title: 'Luz',
                      value: '8.420',
                      suffix: ' lux',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              const _MetricCard(
                icon: Icons.calendar_month_outlined,
                title: 'Próxima rega',
                value: 'hoje às 18:00',
                wide: true,
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class HomeDashboardScreenV2 extends StatelessWidget {
  const HomeDashboardScreenV2({
    required this.plantName,
    required this.plants,
    required this.irrigationMode,
    required this.valve2Mode,
    required this.latestReading,
    required this.bmeSensorOk,
    required this.vemlSensorOk,
    required this.nextIrrigation,
    required this.esp32Online,
    required this.esp32ConsecutiveFailures,
    required this.lastEsp32TelemetryAt,
    required this.waterAvailable,
    required this.activeValve,
    required this.onManualCommand,
    required this.onPlantSelected,
    required this.onEditName,
    required this.onAddPlant,
    required this.onValve2Changed,
    super.key,
  });
  final String plantName;
  final List<String> plants;
  final String irrigationMode;
  final String valve2Mode;
  final SensorReading? latestReading;
  final bool bmeSensorOk;
  final bool vemlSensorOk;
  final String? nextIrrigation;
  final bool esp32Online;
  final int esp32ConsecutiveFailures;
  final DateTime? lastEsp32TelemetryAt;
  final bool waterAvailable;
  final int? activeValve;
  final ValueChanged<int> onManualCommand;
  final ValueChanged<String> onPlantSelected;
  final VoidCallback onEditName;
  final VoidCallback onAddPlant;
  final ValueChanged<String> onValve2Changed;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    child: Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(24, 22, 24, 24),
          decoration: const BoxDecoration(
            color: _greenDark,
            borderRadius: BorderRadius.vertical(bottom: Radius.circular(28)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Monitoramento',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                          ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  IconButton(
                    onPressed: () => showNotificationDrawer(context),
                    icon: const Icon(
                      Icons.notifications_none_rounded,
                      color: Colors.white,
                      size: 30,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Container(
                padding: const EdgeInsets.only(
                  left: 16,
                  right: 8,
                  top: 4,
                  bottom: 4,
                ),
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.white24),
                  borderRadius: BorderRadius.circular(28),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.spa_outlined,
                      color: Colors.white,
                      size: 25,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: plantName,
                          isExpanded: true,
                          dropdownColor: _greenDark,
                          icon: const Icon(
                            Icons.keyboard_arrow_down,
                            color: Colors.white,
                          ),
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                          ),
                          items: [
                            ...plants.map(
                              (name) => DropdownMenuItem(
                                value: name,
                                child: Text(
                                  name,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                            const DropdownMenuItem(
                              value: '__add__',
                              child: Text(
                                '+ Adicionar planta',
                                style: TextStyle(
                                  color: Color(0xFF7FF2B6),
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ],
                          onChanged: (value) {
                            if (value == '__add__') {
                              onAddPlant();
                            } else if (value != null) {
                              onPlantSelected(value);
                            }
                          },
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: onEditName,
                      tooltip: 'Editar nome',
                      icon: const Icon(
                        Icons.edit_outlined,
                        color: Colors.white,
                        size: 19,
                      ),
                    ),
                    const SizedBox.shrink(),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              const Row(
                children: [
                  Icon(Icons.wifi_tethering, color: Colors.white, size: 19),
                  SizedBox(width: 8),
                  Text(
                    'Monitoramento em tempo real',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Icon(
                    Icons.water_drop_outlined,
                    color: Colors.white,
                    size: 19,
                  ),
                  SizedBox(width: 8),
                  Text(
                    'Modo irrigação: ',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    irrigationMode,
                    style: TextStyle(
                      color: Color(0xFF7FF2B6),
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
              if (esp32Online) ...[
                const SizedBox(height: 10),
                const Row(
                  children: [
                    Icon(Icons.circle, size: 10, color: Color(0xFF2DDB96)),
                    SizedBox(width: 7),
                    Text(
                      'ESP32 online',
                      style: TextStyle(
                        color: Color(0xFF7FF2B6),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ] else ...[
                const SizedBox(height: 14),
                _SystemWarningCard(
                  title: 'ESP32 desconectado',
                  message: 'Os comandos estão bloqueados até o dispositivo se conectar novamente.',
                ),
              ],
              if (esp32Online && esp32ConsecutiveFailures > 0) ...[
                const SizedBox(height: 14),
                const _SystemWarningCard(
                  title: 'Conexão instável',
                  message: 'Os comandos estão bloqueados até a conexão ser confirmada novamente.',
                ),
              ],
              if (esp32Online && !waterAvailable) ...[
                const SizedBox(height: 14),
                const _SystemWarningCard(
                  title: 'Reservatório sem água',
                  message: 'Os comandos estão bloqueados até o reservatório ser reabastecido.',
                ),
              ],
              if (esp32Online && (!bmeSensorOk || !vemlSensorOk)) ...[
                const SizedBox(height: 14),
                _SensorWarningCard(
                  bmeSensorOk: bmeSensorOk,
                  vemlSensorOk: vemlSensorOk,
                ),
              ],
              if (irrigationMode == 'Manual') ...[
                const SizedBox(height: 14),
                _ManualHomeControls(
                  valve2Mode: valve2Mode,
                  enabled:
                      esp32Online &&
                      esp32ConsecutiveFailures == 0 &&
                      waterAvailable,
                  activeValve: activeValve,
                  onManualCommand: onManualCommand,
                  onValve2Changed: onValve2Changed,
                ),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
          child: Column(
            children: [
              _MetricCard(
                icon: Icons.water_drop_outlined,
                title: 'Umidade do solo',
                value: latestReading == null
                    ? '—'
                    : latestReading!.soilMoisture.toStringAsFixed(0),
                suffix: latestReading == null ? '' : '%',
                wide: true,
              ),
              const SizedBox(height: 10),
              _MetricCard(
                icon: Icons.thermostat_outlined,
                title: 'Temperatura',
                value: !bmeSensorOk
                    ? '--'
                    : latestReading == null
                    ? '—'
                    : latestReading!.temperature.toStringAsFixed(1),
                suffix: !bmeSensorOk || latestReading == null ? '' : '°C',
                wide: true,
              ),
              const SizedBox(height: 10),
              _MetricCard(
                icon: Icons.cloud_outlined,
                title: 'Umidade do ar',
                value: !bmeSensorOk
                    ? '--'
                    : latestReading == null
                    ? '—'
                    : latestReading!.airHumidity.toStringAsFixed(0),
                suffix: !bmeSensorOk || latestReading == null ? '' : '%',
                wide: true,
              ),
              const SizedBox(height: 10),
              _MetricCard(
                icon: Icons.wb_sunny_outlined,
                title: 'Luz',
                value: !vemlSensorOk
                    ? '--'
                    : latestReading == null
                    ? '—'
                    : latestReading!.illuminance.toStringAsFixed(0),
                suffix: !vemlSensorOk || latestReading == null ? '' : ' lux',
                wide: true,
              ),
              const SizedBox(height: 10),
              _MetricCard(
                icon: Icons.calendar_month_outlined,
                title: 'Próxima rega',
                value: nextIrrigation ?? '—',
                wide: true,
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _ControlPlantHeader extends StatelessWidget {
  const _ControlPlantHeader({
    required this.plantName,
    required this.plants,
    required this.onPlantSelected,
    required this.onEditName,
    required this.onAddPlant,
  });
  final String plantName;
  final List<String> plants;
  final ValueChanged<String> onPlantSelected;
  final VoidCallback onEditName;
  final VoidCallback onAddPlant;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
    decoration: const BoxDecoration(
      color: _greenDark,
      borderRadius: BorderRadius.vertical(bottom: Radius.circular(24)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Monitoramento',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            IconButton(
              onPressed: () => showNotificationDrawer(context),
              icon: const Icon(
                Icons.notifications_none_rounded,
                color: Colors.white,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            const Icon(Icons.spa_outlined, color: Colors.white),
            const SizedBox(width: 8),
            Expanded(
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: plantName,
                  isExpanded: true,
                  dropdownColor: _greenDark,
                  icon: const Icon(
                    Icons.keyboard_arrow_down,
                    color: Colors.white,
                  ),
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                  items: [
                    ...plants.map(
                      (name) => DropdownMenuItem(
                        value: name,
                        child: Text(name, overflow: TextOverflow.ellipsis),
                      ),
                    ),
                    const DropdownMenuItem(
                      value: '__add__',
                      child: Text(
                        '+ Adicionar planta',
                        style: TextStyle(color: Color(0xFF7FF2B6)),
                      ),
                    ),
                  ],
                  onChanged: (value) {
                    if (value == '__add__') {
                      onAddPlant();
                    } else if (value != null) {
                      onPlantSelected(value);
                    }
                  },
                ),
              ),
            ),
            IconButton(
              onPressed: onEditName,
              tooltip: 'Editar nome',
              icon: const Icon(Icons.edit_outlined, color: Colors.white),
            ),
          ],
        ),
      ],
    ),
  );
}

class IrrigationControlMockScreen extends StatefulWidget {
  const IrrigationControlMockScreen({
    required this.plantName,
    required this.plants,
    required this.initialMode,
    required this.initialValve2Mode,
    required this.initialFrequency,
    required this.initialScheduleTimes,
    required this.programmedConfiguration,
    required this.intelligentConfiguration,
    this.initialLightIdeal = 60,
    this.initialManualAutomaticStop = true,
    this.initialManualDuration = 30,
    this.initialManualSafetyTime = 120,
    required this.esp32Online,
    required this.esp32ConsecutiveFailures,
    required this.waterAvailable,
    required this.activeValve,
    required this.onManualCommand,
    required this.onPlantSelected,
    required this.onEditName,
    required this.onAddPlant,
    required this.onModeChanged,
    required this.onValve2Changed,
    required this.onFrequencyChanged,
    required this.onSave,
    super.key,
  });
  final String plantName;
  final List<String> plants;
  final String initialMode;
  final String initialValve2Mode;
  final String initialFrequency;
  final List<ScheduleTimeInput> initialScheduleTimes;
  final PlantModeConfiguration programmedConfiguration;
  final PlantModeConfiguration intelligentConfiguration;
  final double initialLightIdeal;
  final bool initialManualAutomaticStop;
  final double initialManualDuration;
  final double initialManualSafetyTime;
  final bool esp32Online;
  final int esp32ConsecutiveFailures;
  final bool waterAvailable;
  final int? activeValve;
  final ValueChanged<int> onManualCommand;
  final ValueChanged<String> onPlantSelected;
  final VoidCallback onEditName;
  final VoidCallback onAddPlant;
  final ValueChanged<String> onModeChanged;
  final ValueChanged<String> onValve2Changed;
  final ValueChanged<String> onFrequencyChanged;
  final ValueChanged<IrrigationControlConfiguration> onSave;

  @override
  State<IrrigationControlMockScreen> createState() =>
      _IrrigationControlMockScreenState();
}

class IrrigationControlConfiguration {
  const IrrigationControlConfiguration({
    required this.mode,
    required this.valve2Mode,
    required this.frequencyDays,
    required this.finishMode,
    required this.durationSeconds,
    required this.soilTrigger,
    required this.soilHumidityTarget,
    required this.scheduleTimes,
    required this.manualAutomaticStop,
    required this.manualDuration,
    required this.manualSafetyTime,
    required this.lightIdeal,
  });

  final String mode;
  final String valve2Mode;
  final int frequencyDays;
  final String finishMode;
  final int durationSeconds;
  final double soilTrigger;
  final double soilHumidityTarget;
  final List<ScheduleTimeInput> scheduleTimes;
  final bool manualAutomaticStop;
  final double manualDuration;
  final double manualSafetyTime;
  final double lightIdeal;
}

class _ManualHomeControls extends StatelessWidget {
  const _ManualHomeControls({
    required this.valve2Mode,
    required this.enabled,
    required this.activeValve,
    required this.onManualCommand,
    required this.onValve2Changed,
  });
  final String valve2Mode;
  final bool enabled;
  final int? activeValve;
  final ValueChanged<int> onManualCommand;
  final ValueChanged<String> onValve2Changed;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      FilledButton.icon(
        onPressed: enabled ? () => onManualCommand(1) : null,
        icon: const Icon(Icons.water_drop_outlined),
        label: Text(
          'Nebulização — ${activeValve == 1 ? 'Ativa' : 'Desligada'}',
          overflow: TextOverflow.ellipsis,
        ),
      ),
      const SizedBox(height: 10),
      FilledButton.icon(
        onPressed: enabled ? () => onManualCommand(2) : null,
        icon: const Icon(Icons.water_drop_outlined),
        label: Text(
          '$valve2Mode — ${activeValve == 2 ? 'Ativa' : 'Desligada'}',
          overflow: TextOverflow.ellipsis,
        ),
      ),
    ],
  );
}

class _ManualValve2ControlCard extends StatelessWidget {
  const _ManualValve2ControlCard({required this.valve2Mode});
  final String valve2Mode;

  @override
  Widget build(BuildContext context) => _WizardCard(
    icon: Icons.alt_route_rounded,
    title: 'Válvulas',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _ValveDescription(label: 'Válvula 2', value: _valve2DisplayName),
      ],
    ),
  );
}

class _ValveVerticalSummary extends StatelessWidget {
  const _ValveVerticalSummary({required this.valve2Mode});
  final String valve2Mode;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const _ValveDescription(label: 'Válvula 1', value: 'Nebulização'),
      _ValveDescription(label: 'Válvula 2', value: _valve2DisplayName),
    ],
  );
}

// Mantido como referência para uma futura tela dedicada de válvulas.
// ignore: unused_element
class _ValveControlCard extends StatelessWidget {
  const _ValveControlCard({required this.valve2Mode});
  final String valve2Mode;

  @override
  Widget build(BuildContext context) => _WizardCard(
    icon: Icons.alt_route_rounded,
    title: 'Válvulas',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _ValveDescription(label: 'Válvula 1', value: 'Nebulização'),
        const SizedBox(height: 12),
        _ValveDescription(label: 'Válvula 2', value: _valve2DisplayName),
      ],
    ),
  );
}

class _IrrigationControlMockScreenState
    extends State<IrrigationControlMockScreen>
    with SingleTickerProviderStateMixin {
  late String mode;
  String target = 'Duração';
  int frequencyDays = 1;
  double duration = 30;
  double moisture = 35;
  double targetMoisture = 50;
  bool manualAutomaticStop = true;
  double manualDuration = 30;
  double manualSafetyTime = 120;
  bool hasInvalidConfigurationField = false;
  String valve2Mode = _valve2DisplayName;
  final times = <String>[];
  final timeDurations = <double>[];
  final timeValves = <String>[];
  final timeFinishModes = <String>[];
  final timeSoilTriggers = <double>[];
  final timeSoilTargets = <double>[];
  bool isEditingIntelligent = false;
  bool hasUnsavedChanges = false;
  late final AnimationController savePulseController;

  String _validValve(String value) =>
      value == 'valve_1' || value == 'valve_2' ? value : 'valve_2';

  @override
  void initState() {
    super.initState();
    savePulseController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 1),
    );
    mode = widget.initialMode;
    valve2Mode = _valve2DisplayName;
    frequencyDays = int.tryParse(widget.initialFrequency) ?? 1;
    manualAutomaticStop = widget.initialManualAutomaticStop;
    manualDuration = widget.initialManualDuration;
    manualSafetyTime = widget.initialManualSafetyTime;
    _loadModeConfiguration(mode);
  }

  PlantModeConfiguration _configurationForCurrentMode(String selectedMode) =>
      selectedMode == 'Inteligente'
      ? widget.intelligentConfiguration
      : widget.programmedConfiguration;

  void _loadModeConfiguration(String selectedMode) {
    final configuration = _configurationForCurrentMode(selectedMode);
    frequencyDays = configuration.frequencyDays;
    duration = configuration.durationSeconds.toDouble();
    moisture = configuration.soilTrigger.clamp(10.0, 80.0).toDouble();
    targetMoisture = configuration.soilHumidityTarget
        .clamp(20.0, 95.0)
        .toDouble();
    target = configuration.finishMode == 'soil_humidity'
        ? 'Umidade'
        : 'Duração';
    _loadScheduleTimes(configuration.scheduleTimes);
  }

  void _loadScheduleTimes(List<ScheduleTimeInput> configured) {
    times.clear();
    timeDurations.clear();
    timeValves.clear();
    timeFinishModes.clear();
    timeSoilTriggers.clear();
    timeSoilTargets.clear();
    if (configured.isEmpty) return;
    if (configured.every((item) => item.finishMode == 'soil_humidity')) {
      target = 'Umidade';
    }
    times
      ..clear()
      ..addAll(configured.map((item) => item.timeOfDay));
    timeDurations
      ..clear()
      ..addAll(
        configured.map((item) => (item.durationSeconds ?? 30).toDouble()),
      );
    timeValves
      ..clear()
      ..addAll(configured.map((item) => _validValve(item.valve)));
    timeFinishModes
      ..clear()
      ..addAll(configured.map((item) => _validFinishMode(item.finishMode)));
    timeSoilTriggers
      ..clear()
      ..addAll(
        configured.map((item) => item.soilTrigger.clamp(10.0, 80.0).toDouble()),
      );
    timeSoilTargets
      ..clear()
      ..addAll(
        configured.map(
          (item) => item.soilHumidityTarget.clamp(20.0, 95.0).toDouble(),
        ),
      );
  }

  String _validFinishMode(String value) =>
      value == 'duration' || value == 'soil_humidity' ? value : 'duration';

  void changeMode(String value) {
    setState(() {
      mode = value;
      isEditingIntelligent = false;
      _loadModeConfiguration(value);
    });
    markChanged();
  }

  void markChanged() {
    if (hasUnsavedChanges) return;
    setState(() => hasUnsavedChanges = true);
    savePulseController.repeat(reverse: true);
  }

  void _setConfigurationFieldValidity(bool isValid) {
    if (hasInvalidConfigurationField == !isValid) return;
    setState(() => hasInvalidConfigurationField = !isValid);
    markChanged();
  }

  void saveChanges() {
    final configuration = IrrigationControlConfiguration(
      mode: mode,
      valve2Mode: valve2Mode,
      frequencyDays: frequencyDays,
      finishMode: target,
      durationSeconds: duration.round(),
      soilTrigger: moisture,
      soilHumidityTarget: targetMoisture,
      lightIdeal: widget.initialLightIdeal,
      scheduleTimes: [
        for (var index = 0; index < times.length; index++)
          ScheduleTimeInput(
            timeOfDay: times[index],
            durationSeconds: timeDurations[index].round(),
            valve: timeValves[index],
            finishMode: timeFinishModes[index],
            soilTrigger: timeSoilTriggers[index],
            soilHumidityTarget: timeSoilTargets[index],
          ),
      ],
      manualAutomaticStop: manualAutomaticStop,
      manualDuration: manualDuration,
      manualSafetyTime: manualSafetyTime,
    );
    setState(() => hasUnsavedChanges = false);
    savePulseController.stop();
    savePulseController.reset();
    widget.onSave(configuration);
    widget.onModeChanged(mode);
    widget.onValve2Changed(valve2Mode);
    widget.onFrequencyChanged(frequencyDays.toString());
  }

  @override
  void dispose() {
    savePulseController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant IrrigationControlMockScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialMode != widget.initialMode ||
        oldWidget.initialValve2Mode != widget.initialValve2Mode ||
        oldWidget.initialFrequency != widget.initialFrequency ||
        oldWidget.initialScheduleTimes != widget.initialScheduleTimes ||
        oldWidget.programmedConfiguration != widget.programmedConfiguration ||
        oldWidget.intelligentConfiguration != widget.intelligentConfiguration ||
        oldWidget.initialManualAutomaticStop !=
            widget.initialManualAutomaticStop ||
        oldWidget.initialManualDuration != widget.initialManualDuration ||
        oldWidget.initialManualSafetyTime != widget.initialManualSafetyTime) {
      mode = widget.initialMode;
      valve2Mode = _valve2DisplayName;
      frequencyDays = int.tryParse(widget.initialFrequency) ?? 1;
      manualAutomaticStop = widget.initialManualAutomaticStop;
      manualDuration = widget.initialManualDuration;
      manualSafetyTime = widget.initialManualSafetyTime;
      _loadModeConfiguration(mode);
      hasUnsavedChanges = false;
      savePulseController.stop();
      savePulseController.reset();
      isEditingIntelligent = false;
    }
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _ControlPlantHeader(
          plantName: widget.plantName,
          plants: widget.plants,
          onPlantSelected: widget.onPlantSelected,
          onEditName: widget.onEditName,
          onAddPlant: widget.onAddPlant,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Controle de irrigação',
                style: Theme.of(context).textTheme.headlineSmall
                    ?.copyWith(color: _greenDark, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              const Text(
                'Escolha o modo de funcionamento e ajuste seus parâmetros.',
                style: TextStyle(color: Colors.black54, fontSize: 15),
              ),
              const SizedBox(height: 22),
              _WizardCard(
                icon: Icons.water_drop_outlined,
                title: 'Modo de irrigação',
                child: DropdownButtonFormField<String>(
                  initialValue: mode,
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'Manual', child: Text('Manual')),
                    DropdownMenuItem(
                      value: 'Programado',
                      child: Text('Programado'),
                    ),
                    DropdownMenuItem(
                      value: 'Inteligente',
                      child: Text('Inteligente'),
                    ),
                  ],
                  onChanged: (value) {
                    if (value != null) changeMode(value);
                  },
                ),
              ),
              const SizedBox(height: 16),
              if (mode == 'Manual') _buildManualControlV2(),
              if (mode == 'Programado' || mode == 'Inteligente')
                _buildProgrammedControlV3(),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: AnimatedBuilder(
                  animation: savePulseController,
                  builder: (context, child) => Transform.scale(
                    scale: hasUnsavedChanges
                        ? 1 + savePulseController.value * .035
                        : 1,
                    child: child,
                  ),
                  child: FilledButton.icon(
                    onPressed:
                        hasUnsavedChanges && !hasInvalidConfigurationField
                        ? saveChanges
                        : null,
                    icon: const Icon(Icons.save_outlined),
                    label: const Text('Salvar alterações'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _buildManualControlV2() => _WizardCard(
    icon: Icons.touch_app_outlined,
    title: 'Controle manual',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildManualSafetyControl(),
        const SizedBox(height: 12),
        const Text(
          'O modo manual não possui programação automática.',
          style: TextStyle(color: Colors.black54),
        ),
        const SizedBox(height: 14),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FilledButton.icon(
              onPressed:
                  widget.esp32Online &&
                      widget.esp32ConsecutiveFailures == 0 &&
                      widget.waterAvailable &&
                      !hasUnsavedChanges
                  ? () => widget.onManualCommand(1)
                  : null,
              icon: const Icon(Icons.water_drop),
              label: Text(
                'Nebulização — ${widget.activeValve == 1 ? 'Ativa' : 'Desligada'}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed:
                  widget.esp32Online &&
                      widget.esp32ConsecutiveFailures == 0 &&
                      widget.waterAvailable &&
                      !hasUnsavedChanges
                  ? () => widget.onManualCommand(2)
                  : null,
              icon: const Icon(Icons.water_drop),
              label: Text(
                '$valve2Mode — ${widget.activeValve == 2 ? 'Ativa' : 'Desligada'}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        const Text(
          'Os comandos serão habilitados quando o ESP32 estiver conectado.',
          style: TextStyle(fontSize: 12, color: Colors.black45),
        ),
      ],
    ),
  );

  Widget _buildManualSafetyControl() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text(
        'Segurança da irrigação manual',
        style: TextStyle(fontWeight: FontWeight.w700),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Desativação automática'),
        subtitle: Text(
          manualAutomaticStop
              ? 'Fecha a válvula ao fim do tempo escolhido.'
              : 'Ativa o tempo máximo de segurança do ESP32.',
        ),
        value: manualAutomaticStop,
        onChanged: (value) {
          setState(() {
            manualAutomaticStop = value;
            hasInvalidConfigurationField = false;
          });
          markChanged();
        },
      ),
      // Duração manual ativa: valores inválidos desabilitam o salvamento.
      _NumericDurationField(
        key: ValueKey(
          manualAutomaticStop ? 'manual-automatic' : 'manual-safety',
        ),
        value: manualAutomaticStop ? manualDuration : manualSafetyTime,
        onValidityChanged: (isValid) {
          _setConfigurationFieldValidity(isValid);
        },
        onChanged: (value) {
          setState(() {
            if (manualAutomaticStop) {
              manualDuration = value;
            } else {
              manualSafetyTime = value;
            }
          });
          markChanged();
        },
      ),
      if (!manualAutomaticStop)
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text(
            'Ao atingir o limite, a bomba será desligada e a trava de segurança será notificada.',
            style: TextStyle(color: Colors.black54, fontSize: 12),
          ),
        ),
    ],
  );

  Widget _buildFrequencySelector() => TextFormField(
    keyboardType: TextInputType.number,
    initialValue: frequencyDays.toString(),
    decoration: const InputDecoration(
      labelText: 'Intervalo entre regas',
      prefixText: 'A cada ',
      suffixText: ' dia(s)',
      border: OutlineInputBorder(),
    ),
    autovalidateMode: AutovalidateMode.onUserInteraction,
    validator: (text) {
      final parsed = int.tryParse(text?.trim() ?? '');
      return parsed == null || parsed <= 0 ? 'Informe pelo menos 1 dia' : null;
    },
    onChanged: (value) {
      final parsed = int.tryParse(value);
      final isValid = parsed != null && parsed > 0;
      _setConfigurationFieldValidity(isValid);
      if (isValid) {
        setState(() => frequencyDays = parsed.clamp(1, 30));
        markChanged();
      }
    },
  );

  // Versão anterior mantida como referência visual.
  // ignore: unused_element
  Widget _buildManualControl() => _WizardCard(
    icon: Icons.touch_app_outlined,
    title: 'Controle manual',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _ManualValve2ControlCard(valve2Mode: valve2Mode),
        const SizedBox(height: 12),
        const Text(
          'O modo manual não possui programação automática.',
          style: TextStyle(color: Colors.black54),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: null,
                icon: const Icon(Icons.water_drop),
                label: const Text('Válvula 1'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                onPressed: null,
                icon: const Icon(Icons.water_drop),
                label: const Text('Válvula 2'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        const Text(
          'Os comandos serão habilitados quando o ESP32 estiver conectado.',
          style: TextStyle(fontSize: 12, color: Colors.black45),
        ),
      ],
    ),
  );

  Widget _buildControlTimeRow(int index) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Text('Horário ${index + 1}'),
          const Spacer(),
          OutlinedButton.icon(
            onPressed: () => _selectControlTime(index),
            icon: const Icon(Icons.access_time, size: 18),
            label: Text(times[index]),
          ),
          if (times.length > 1)
            IconButton(
              onPressed: () {
                setState(() {
                  times.removeAt(index);
                  timeDurations.removeAt(index);
                  timeValves.removeAt(index);
                  timeFinishModes.removeAt(index);
                  timeSoilTriggers.removeAt(index);
                  timeSoilTargets.removeAt(index);
                });
                markChanged();
              },
              icon: const Icon(Icons.delete_outline),
            ),
        ],
      ),
      if (timeFinishModes[index] == 'duration')
        _NumericDurationField(
          value: timeDurations[index],
          onValidityChanged: _setConfigurationFieldValidity,
          onChanged: (value) {
            setState(() => timeDurations[index] = value);
            markChanged();
          },
        ),
      const SizedBox(height: 8),
      DropdownButtonFormField<String>(
        initialValue: _validValve(timeValves[index]),
        isExpanded: true,
        decoration: const InputDecoration(
          labelText: 'Válvula utilizada nesta rega',
          border: OutlineInputBorder(),
        ),
        items: [
          const DropdownMenuItem(
            value: 'valve_1',
            child: Text(
              'Válvula 1 — Nebulização',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          DropdownMenuItem(
            value: 'valve_2',
            child: Text(
              'Válvula 2 — $valve2Mode',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
        onChanged: (value) {
          if (value == null) return;
          setState(() => timeValves[index] = value);
          markChanged();
        },
      ),
      const SizedBox(height: 8),
      DropdownButtonFormField<String>(
        initialValue: _validFinishMode(timeFinishModes[index]),
        decoration: const InputDecoration(
          labelText: 'Finalizar este horario por',
          border: OutlineInputBorder(),
        ),
        items: const [
          DropdownMenuItem(value: 'duration', child: Text('Duracao')),
          DropdownMenuItem(
            value: 'soil_humidity',
            child: Text('Umidade do solo'),
          ),
        ],
        onChanged: (value) {
          if (value == null) return;
          setState(() => timeFinishModes[index] = value);
          markChanged();
        },
      ),
      if (timeFinishModes[index] == 'soil_humidity') ...[
        const SizedBox(height: 8),
        _NumericDurationField(
          value: timeDurations[index],
          labelText: 'Tempo máximo de segurança (segundos)',
          onValidityChanged: _setConfigurationFieldValidity,
          onChanged: (value) {
            setState(() => timeDurations[index] = value);
            markChanged();
          },
        ),
        const SizedBox(height: 8),
        Text('Iniciar abaixo de ${timeSoilTriggers[index].round()}%'),
        Slider(
          value: timeSoilTriggers[index],
          min: 10,
          max: 80,
          divisions: 70,
          activeColor: _green,
          onChanged: (value) {
            setState(() => timeSoilTriggers[index] = value);
            markChanged();
          },
        ),
        Text('Finalizar ao atingir ${timeSoilTargets[index].round()}%'),
        Slider(
          value: timeSoilTargets[index],
          min: 20,
          max: 95,
          divisions: 75,
          activeColor: _green,
          onChanged: (value) {
            setState(() => timeSoilTargets[index] = value);
            markChanged();
          },
        ),
      ],
    ],
  );

  String _nextControlTime() {
    final hour = (12 + times.length) % 24;
    return '${hour.toString().padLeft(2, '0')}:00';
  }

  Widget _buildProgrammedControlV3() => _WizardCard(
    icon: Icons.schedule_rounded,
    headerAction: mode == 'Inteligente'
        ? IconButton(
            tooltip: isEditingIntelligent
                ? 'Concluir edição'
                : 'Editar configuração inteligente',
            onPressed: () =>
                setState(() => isEditingIntelligent = !isEditingIntelligent),
            icon: Icon(
              isEditingIntelligent ? Icons.check_rounded : Icons.edit_outlined,
              color: _green,
            ),
          )
        : null,
    title: 'Programação de regas',
    child: IgnorePointer(
      ignoring: mode == 'Inteligente' && !isEditingIntelligent,
      child: Opacity(
        opacity: mode == 'Inteligente' && !isEditingIntelligent ? .58 : 1,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _ValveVerticalSummary(valve2Mode: valve2Mode),
            const SizedBox(height: 14),
            _buildFrequencySelector(),
            const SizedBox(height: 12),
            Row(
              children: [
                const Text(
                  'Regas por dia',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                const Spacer(),
                IconButton(
                  onPressed: times.length <= 1
                      ? null
                      : () {
                          setState(() {
                            times.removeLast();
                            timeDurations.removeLast();
                            timeValves.removeLast();
                            timeFinishModes.removeLast();
                            timeSoilTriggers.removeLast();
                            timeSoilTargets.removeLast();
                          });
                          markChanged();
                        },
                  icon: const Icon(Icons.remove_circle_outline),
                ),
                Text(
                  '${times.length}',
                  style: const TextStyle(
                    color: _green,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                IconButton(
                  onPressed: times.length >= 6
                      ? null
                      : () {
                          setState(() {
                            times.add(_nextControlTime());
                            timeDurations.add(30);
                            timeValves.add('valve_2');
                            timeFinishModes.add('duration');
                            timeSoilTriggers.add(35);
                            timeSoilTargets.add(50);
                          });
                          markChanged();
                        },
                  icon: const Icon(Icons.add_circle_outline),
                ),
              ],
            ),
            ...List.generate(
              times.length,
              (index) => _buildControlTimeRow(index),
            ),
            if (mode == '__legacy_global_finish_mode__') ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: target,
                decoration: const InputDecoration(
                  labelText: 'Finalizar cada rega por',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(value: 'Duração', child: Text('Duração')),
                  DropdownMenuItem(
                    value: 'Umidade',
                    child: Text('Umidade do solo'),
                  ),
                ],
                onChanged: (value) {
                  setState(() => target = value ?? target);
                  markChanged();
                },
              ),
              const SizedBox(height: 12),
              if (target == 'Umidade') ...[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Iniciar irrigação abaixo de'),
                    Text(
                      '${moisture.round()}%',
                      style: const TextStyle(
                        color: _green,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
                Slider(
                  value: moisture,
                  min: 10,
                  max: 80,
                  divisions: 70,
                  activeColor: _green,
                  onChanged: (value) {
                    setState(() => moisture = value);
                    markChanged();
                  },
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Finalizar ao atingir'),
                    Text(
                      '${targetMoisture.round()}%',
                      style: const TextStyle(
                        color: _green,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
                Slider(
                  value: targetMoisture,
                  min: 20,
                  max: 95,
                  divisions: 75,
                  activeColor: _green,
                  onChanged: (value) {
                    setState(() => targetMoisture = value);
                    markChanged();
                  },
                ),
              ],
            ],
          ],
        ),
      ),
    ),
  );

  // Versão anterior mantida como referência visual.
  // ignore: unused_element
  Widget _buildProgrammedControlV2() => _WizardCard(
    icon: Icons.schedule_rounded,
    title: 'Programação de regas',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${times.length} regas por dia',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        ...List.generate(
          times.length,
          (index) => Row(
            children: [
              Text('Rega ${index + 1}'),
              const Spacer(),
              OutlinedButton.icon(
                onPressed: null,
                icon: const Icon(Icons.access_time, size: 18),
                label: Text(times[index]),
              ),
            ],
          ),
        ),
        DropdownButtonFormField<String>(
          initialValue: target,
          decoration: const InputDecoration(
            labelText: 'Finalizar cada rega por',
            border: OutlineInputBorder(),
          ),
          items: const [
            DropdownMenuItem(value: 'Duração', child: Text('Duração')),
            DropdownMenuItem(value: 'Umidade', child: Text('Umidade do solo')),
          ],
          onChanged: (value) => setState(() => target = value ?? target),
        ),
        const SizedBox(height: 12),
        if (target == 'Duração')
          _NumericDurationField(
            value: duration,
            onChanged: (value) => setState(() => duration = value),
          ),
        if (target == 'Umidade')
          Slider(
            value: moisture,
            min: 10,
            max: 80,
            divisions: 70,
            activeColor: _green,
            onChanged: (value) => setState(() => moisture = value),
          ),
      ],
    ),
  );

  // Versão anterior mantida como referência visual.
  // ignore: unused_element
  Widget _buildProgrammedControl() => _WizardCard(
    icon: Icons.schedule_rounded,
    title: 'Programação de regas',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${times.length} regas por dia',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 10),
        ...List.generate(
          times.length,
          (index) => Row(
            children: [
              Text('Rega ${index + 1}'),
              const Spacer(),
              OutlinedButton.icon(
                onPressed: null,
                icon: const Icon(Icons.access_time, size: 18),
                label: Text(times[index]),
              ),
              IconButton(
                onPressed: times.length > 1
                    ? () => setState(() => times.removeAt(index))
                    : null,
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: times.length >= 6
              ? null
              : () => setState(() => times.add(_nextControlTime())),
          icon: const Icon(Icons.add),
          label: const Text('Adicionar horário'),
        ),
        const SizedBox(height: 14),
        DropdownButtonFormField<String>(
          initialValue: target,
          decoration: const InputDecoration(
            labelText: 'Finalizar cada rega por',
            border: OutlineInputBorder(),
          ),
          items: const [
            DropdownMenuItem(value: 'Duração', child: Text('Duração')),
            DropdownMenuItem(value: 'Umidade', child: Text('Umidade do solo')),
          ],
          onChanged: (value) => setState(() => target = value ?? target),
        ),
        const SizedBox(height: 12),
        if (target == 'Duração') ...[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('Duração'),
              Text(
                '${duration.round()} segundos',
                style: const TextStyle(
                  color: _green,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          Slider(
            value: duration,
            min: 5,
            max: 300,
            divisions: 59,
            activeColor: _green,
            onChanged: (value) => setState(() => duration = value),
          ),
        ],
        if (target == 'Umidade') ...[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('Gatilho'),
              Text(
                'Abaixo de ${moisture.round()}%',
                style: const TextStyle(
                  color: _green,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          Slider(
            value: moisture,
            min: 10,
            max: 80,
            divisions: 70,
            activeColor: _green,
            onChanged: (value) => setState(() => moisture = value),
          ),
        ],
      ],
    ),
  );

  // ignore: unused_element
  Widget _buildIntelligentControlV4() => _WizardCard(
    icon: Icons.auto_awesome,
    title: 'Configuração sugerida pela IA',
    headerAction: IconButton(
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      onPressed: () =>
          setState(() => isEditingIntelligent = !isEditingIntelligent),
      tooltip: isEditingIntelligent
          ? 'Bloquear configuração'
          : 'Editar configuração',
      icon: Icon(
        isEditingIntelligent ? Icons.lock_open_rounded : Icons.edit_outlined,
        color: _green,
        size: 22,
      ),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Configuração protegida. Toque no lápis para editar.',
          style: TextStyle(color: Colors.black54),
        ),
        const SizedBox(height: 6),
        const Text(
          'Sugestão atual: inundação por 30 segundos abaixo de 35% de umidade.',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 14),
        const _ValveDescription(label: 'Válvula 1', value: 'Nebulização'),
        const _ValveDescription(label: 'Válvula 2', value: _valve2DisplayName),
        const SizedBox(height: 14),
        IgnorePointer(
          ignoring: !isEditingIntelligent,
          child: Opacity(
            opacity: isEditingIntelligent ? 1 : .58,
            child: _buildIntelligentFieldsCleanV2(),
          ),
        ),
      ],
    ),
  );

  // Versão anterior mantida como referência visual.
  // ignore: unused_element
  Widget _buildIntelligentControlV3() => _WizardCard(
    icon: Icons.auto_awesome,
    title: 'Configuração sugerida pela IA',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Align(
          alignment: Alignment.topRight,
          child: IconButton(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            onPressed: () =>
                setState(() => isEditingIntelligent = !isEditingIntelligent),
            tooltip: isEditingIntelligent
                ? 'Bloquear configuração'
                : 'Editar configuração',
            icon: Icon(
              isEditingIntelligent
                  ? Icons.lock_open_rounded
                  : Icons.edit_outlined,
              color: _green,
              size: 22,
            ),
          ),
        ),
        const Text(
          'Configuração protegida. Toque no lápis para editar.',
          style: TextStyle(color: Colors.black54),
        ),
        const SizedBox(height: 6),
        const Text(
          'Sugestão atual: inundação por 30 segundos abaixo de 35% de umidade.',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 14),
        const _ValveDescription(label: 'Válvula 1', value: 'Nebulização'),
        const _ValveDescription(label: 'Válvula 2', value: _valve2DisplayName),
        const SizedBox(height: 14),
        IgnorePointer(
          ignoring: !isEditingIntelligent,
          child: Opacity(
            opacity: isEditingIntelligent ? 1 : .58,
            child: _buildIntelligentFieldsClean(),
          ),
        ),
      ],
    ),
  );

  Widget _buildIntelligentFieldsCleanV2() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _buildFrequencySelector(),
      const SizedBox(height: 12),
      Row(
        children: [
          const Text(
            'Regas por dia',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const Spacer(),
          IconButton(
            onPressed: times.length <= 1
                ? null
                : () {
                    setState(() {
                      times.removeLast();
                      timeDurations.removeLast();
                      timeValves.removeLast();
                      timeFinishModes.removeLast();
                      timeSoilTriggers.removeLast();
                      timeSoilTargets.removeLast();
                    });
                    markChanged();
                  },
            icon: const Icon(Icons.remove_circle_outline),
          ),
          Text(
            '${times.length}',
            style: const TextStyle(color: _green, fontWeight: FontWeight.w800),
          ),
          IconButton(
            onPressed: times.length >= 6
                ? null
                : () {
                    setState(() {
                      times.add(_nextControlTime());
                      timeDurations.add(30);
                      timeValves.add('valve_2');
                      timeFinishModes.add('duration');
                      timeSoilTriggers.add(35);
                      timeSoilTargets.add(50);
                    });
                    markChanged();
                  },
            icon: const Icon(Icons.add_circle_outline),
          ),
        ],
      ),
      ...List.generate(times.length, (index) => _buildControlTimeRow(index)),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(
        initialValue: target,
        decoration: const InputDecoration(
          labelText: 'Finalizar irrigação por',
          border: OutlineInputBorder(),
        ),
        items: const [
          DropdownMenuItem(value: 'Duração', child: Text('Duração')),
          DropdownMenuItem(value: 'Umidade', child: Text('Umidade do solo')),
        ],
        onChanged: (value) {
          setState(() => target = value ?? target);
          markChanged();
        },
      ),
      const SizedBox(height: 12),
      if (target == 'Umidade') ...[
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Iniciar irrigação abaixo de'),
            Text(
              '${moisture.round()}%',
              style: const TextStyle(
                color: _green,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
        Slider(
          value: moisture,
          min: 10,
          max: 80,
          divisions: 70,
          activeColor: _green,
          onChanged: (value) {
            setState(() => moisture = value);
            markChanged();
          },
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Finalizar ao atingir'),
            Text(
              '${targetMoisture.round()}%',
              style: const TextStyle(
                color: _green,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
        Slider(
          value: targetMoisture,
          min: 20,
          max: 95,
          divisions: 75,
          activeColor: _green,
          onChanged: (value) {
            setState(() => targetMoisture = value);
            markChanged();
          },
        ),
      ],
    ],
  );

  // Versão anterior mantida como referência visual.
  // ignore: unused_element
  Widget _buildIntelligentFieldsClean() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          const Text(
            'Regas por dia',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const Spacer(),
          IconButton(
            onPressed: times.length <= 1
                ? null
                : () => setState(() => times.removeLast()),
            icon: const Icon(Icons.remove_circle_outline),
          ),
          Text(
            '${times.length}',
            style: const TextStyle(color: _green, fontWeight: FontWeight.w800),
          ),
          IconButton(
            onPressed: times.length >= 6
                ? null
                : () => setState(() => times.add(_nextControlTime())),
            icon: const Icon(Icons.add_circle_outline),
          ),
        ],
      ),
      ...List.generate(
        times.length,
        (index) => Row(
          children: [
            Text('Horário ${index + 1}'),
            const Spacer(),
            OutlinedButton.icon(
              onPressed: () => _selectControlTime(index),
              icon: const Icon(Icons.access_time, size: 18),
              label: Text(times[index]),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(
        initialValue: target,
        decoration: const InputDecoration(
          labelText: 'Finalizar irrigação por',
          border: OutlineInputBorder(),
        ),
        items: const [
          DropdownMenuItem(value: 'Duração', child: Text('Duração')),
          DropdownMenuItem(value: 'Umidade', child: Text('Umidade do solo')),
        ],
        onChanged: (value) => setState(() => target = value ?? target),
      ),
      const SizedBox(height: 12),
      if (target == 'Duração') ...[
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Duração'),
            Text(
              '${duration.round()} segundos',
              style: const TextStyle(
                color: _green,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
        Slider(
          value: duration,
          min: 5,
          max: 300,
          divisions: 59,
          activeColor: _green,
          onChanged: (value) => setState(() => duration = value),
        ),
      ],
      if (target == 'Umidade') ...[
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Gatilho'),
            Text(
              'Abaixo de ${moisture.round()}%',
              style: const TextStyle(
                color: _green,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
        Slider(
          value: moisture,
          min: 10,
          max: 80,
          divisions: 70,
          activeColor: _green,
          onChanged: (value) => setState(() => moisture = value),
        ),
      ],
    ],
  );

  // Versão anterior mantida como referência visual.
  // ignore: unused_element
  Widget _buildIntelligentControlV2() => _WizardCard(
    icon: Icons.auto_awesome,
    title: 'Configuração sugerida pela IA',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Configuração protegida. Toque no lápis para editar.',
                style: TextStyle(color: Colors.black54),
              ),
            ),
            IconButton(
              onPressed: () =>
                  setState(() => isEditingIntelligent = !isEditingIntelligent),
              tooltip: isEditingIntelligent
                  ? 'Bloquear configuração'
                  : 'Editar configuração',
              icon: Icon(
                isEditingIntelligent
                    ? Icons.lock_open_rounded
                    : Icons.edit_outlined,
                color: _green,
              ),
            ),
          ],
        ),
        const Text(
          'Sugestão atual: inundação por 30 segundos abaixo de 35% de umidade.',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 14),
        const _ValveDescription(label: 'Válvula 1', value: 'Nebulização'),
        const _ValveDescription(label: 'Válvula 2', value: _valve2DisplayName),
        const SizedBox(height: 14),
        IgnorePointer(
          ignoring: !isEditingIntelligent,
          child: Opacity(
            opacity: isEditingIntelligent ? 1 : .58,
            child: _buildIntelligentFields(),
          ),
        ),
      ],
    ),
  );

  Widget _buildIntelligentFields() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const _ValveDescription(label: 'Válvula 1', value: 'Nebulização'),
      const SizedBox(height: 10),
      const _ValveDescription(label: 'Válvula 2', value: _valve2DisplayName),
      const SizedBox(height: 14),
      Row(
        children: [
          const Text(
            'Regas por dia',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const Spacer(),
          IconButton(
            onPressed: times.length <= 1
                ? null
                : () => setState(() => times.removeLast()),
            icon: const Icon(Icons.remove_circle_outline),
          ),
          Text(
            '${times.length}',
            style: const TextStyle(color: _green, fontWeight: FontWeight.w800),
          ),
          IconButton(
            onPressed: times.length >= 6
                ? null
                : () => setState(() => times.add(_nextControlTime())),
            icon: const Icon(Icons.add_circle_outline),
          ),
        ],
      ),
      ...List.generate(
        times.length,
        (index) => Row(
          children: [
            Text('Horário ${index + 1}'),
            const Spacer(),
            OutlinedButton.icon(
              onPressed: () => _selectControlTime(index),
              icon: const Icon(Icons.access_time, size: 18),
              label: Text(times[index]),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(
        initialValue: target,
        decoration: const InputDecoration(
          labelText: 'Finalizar irrigação por',
          border: OutlineInputBorder(),
        ),
        items: const [
          DropdownMenuItem(value: 'Duração', child: Text('Duração')),
          DropdownMenuItem(value: 'Umidade', child: Text('Umidade do solo')),
        ],
        onChanged: (value) => setState(() => target = value ?? target),
      ),
      const SizedBox(height: 12),
      if (target == 'Duração') ...[
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Duração'),
            Text(
              '${duration.round()} segundos',
              style: const TextStyle(
                color: _green,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
        Slider(
          value: duration,
          min: 5,
          max: 300,
          divisions: 59,
          activeColor: _green,
          onChanged: (value) => setState(() => duration = value),
        ),
      ],
      if (target == 'Umidade') ...[
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Gatilho'),
            Text(
              'Abaixo de ${moisture.round()}%',
              style: const TextStyle(
                color: _green,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
        Slider(
          value: moisture,
          min: 10,
          max: 80,
          divisions: 70,
          activeColor: _green,
          onChanged: (value) => setState(() => moisture = value),
        ),
      ],
    ],
  );

  Future<void> _selectControlTime(int index) async {
    final parts = times[index].split(':');
    final selected = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: int.parse(parts[0]),
        minute: int.parse(parts[1]),
      ),
    );
    if (selected == null) return;
    setState(
      () => times[index] =
          '${selected.hour.toString().padLeft(2, '0')}:${selected.minute.toString().padLeft(2, '0')}',
    );
    markChanged();
    markChanged();
  }

  // Mantido como referência da primeira versão visual.
  // ignore: unused_element
  Widget _buildIntelligentControl() => _WizardCard(
    icon: Icons.auto_awesome,
    title: 'Configuração sugerida pela IA',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Modo inteligente usa o modo de irrigação recomendado pela IA.',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        const Text(
          'Sugestão atual: gotejamento por 30 segundos abaixo de 35% de umidade.',
          style: TextStyle(color: Colors.black54),
        ),
        const SizedBox(height: 14),
        DropdownButtonFormField<String>(
          initialValue: target,
          decoration: const InputDecoration(
            labelText: 'A irrigação termina por',
            border: OutlineInputBorder(),
          ),
          items: const [
            DropdownMenuItem(value: 'Duração', child: Text('Duração')),
            DropdownMenuItem(value: 'Umidade', child: Text('Umidade do solo')),
          ],
          onChanged: (value) => setState(() => target = value ?? target),
        ),
        const SizedBox(height: 12),
        if (target == 'Duração')
          Slider(
            value: duration,
            min: 5,
            max: 300,
            divisions: 59,
            activeColor: _green,
            onChanged: (value) => setState(() => duration = value),
          ),
        if (target == 'Umidade')
          Slider(
            value: moisture,
            min: 10,
            max: 80,
            divisions: 70,
            activeColor: _green,
            onChanged: (value) => setState(() => moisture = value),
          ),
      ],
    ),
  );
}

class PlantInfoMockScreen extends StatefulWidget {
  const PlantInfoMockScreen({
    required this.plantName,
    this.plantLightIdeal = 60,
    required this.irrigationMode,
    this.plantId,
    this.notificationStore,
    this.historyStore,
    this.onSignOut,
    this.onHistoryCleared,
    required this.onEdit,
    required this.onRename,
    required this.onDelete,
    this.esp32WifiName = '',
    this.esp32BaseUrl,
    super.key,
  });
  final String plantName;
  final double plantLightIdeal;
  final String irrigationMode;
  final String? plantId;
  final SupabaseNotificationStore? notificationStore;
  final SupabaseHistoryStore? historyStore;
  final Future<void> Function()? onSignOut;
  final VoidCallback? onHistoryCleared;
  final VoidCallback onEdit;
  final ValueChanged<String> onRename;
  final Future<void> Function() onDelete;
  final String esp32WifiName;
  final String? esp32BaseUrl;

  @override
  State<PlantInfoMockScreen> createState() => _PlantInfoMockScreenState();
}

class _PlantInfoMockScreenState extends State<PlantInfoMockScreen> {
  static const _drySoilNotificationKey = 'Solo seco \u2014 hora de regar';
  static const _dryAirNotificationKey =
      'Sugest\u00e3o de nebuliza\u00e7\u00e3o';
  final notificationSettings = <String, bool>{
    '\u0049rriga\u00e7\u00e3o realizada': true,
    'Luminosidade excedente': false,
    'Luminosidade insuficiente': false,
    'Estresse t\u00e9rmico': false,
    'Solo seco \u2014 hora de regar': false,
    'Sugest\u00e3o de nebuliza\u00e7\u00e3o': false,
    'Confirma\u00e7\u00e3o de fim de rega manual': true,
    'Trava de seguran\u00e7a (watchdog)': true,
  };
  double lightLimit = 80;
  double insufficientLightLimit = 100;
  double thermalLimit = 30;
  double drySoilLimit = 35;
  double dryAirLimit = 35;
  bool _notificationsLoading = true;

  int _lightPercentToLux(double value) =>
      (value / 100 * _MockAppShellState._configuredVemlMaxLux).round();

  int get _insufficientLightLux =>
      _lightPercentToLux(widget.plantLightIdeal * insufficientLightLimit / 100);

  bool get isManualMode => widget.irrigationMode == 'Manual';

  String? _notificationSubtitle(String label) {
    if (label == 'Luminosidade insuficiente') {
      return 'Usa o valor ideal da planta. Alertas bloqueados das 17:00 às 05:00.';
    }
    if (label == 'Luminosidade excedente') {
      return 'Alertas bloqueados das 17:00 às 05:00.';
    }
    if ((label == _drySoilNotificationKey || label == _dryAirNotificationKey) &&
        !isManualMode) {
      return 'Disponível somente no modo manual';
    }
    return null;
  }

  Future<void> _changeWifiConnection() async {
    final baseUrl = widget.esp32BaseUrl;
    if (baseUrl == null || baseUrl.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('ESP32 não encontrado na rede local.')),
      );
      return;
    }
    final service = Esp32LocalService();
    final passwordController = TextEditingController();
    try {
      await service.bindToWifiNetwork();
      final networks = await service.scanNetworks(baseUrl: baseUrl);
      if (!mounted) return;
      if (networks.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Nenhuma rede Wi-Fi encontrada.')),
        );
        return;
      }
      var selectedSsid = networks.first.ssid;
      final result = await showDialog<Map<String, String>?>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('Trocar conexão Wi-Fi'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: selectedSsid,
                  decoration: const InputDecoration(
                    labelText: 'Rede Wi-Fi',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final network in networks)
                      DropdownMenuItem(
                        value: network.ssid,
                        child: Text(network.ssid),
                      ),
                  ],
                  onChanged: (value) => setDialogState(
                    () => selectedSsid = value ?? selectedSsid,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: passwordController,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Senha da rede',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, {
                  'ssid': selectedSsid,
                  'password': passwordController.text,
                }),
                child: const Text('Salvar'),
              ),
            ],
          ),
        ),
      );
      if (result == null) return;
      await service.configureNetwork(
        baseUrl: baseUrl,
        ssid: result['ssid']!,
        password: result['password']!,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Rede enviada ao ESP32. Ele será reiniciado.'),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Não foi possível trocar o Wi-Fi: $error')),
      );
    } finally {
      passwordController.dispose();
    }
  }

  @override
  void initState() {
    super.initState();
    unawaited(
      _loadNotificationPreferences().catchError((_) {
        if (mounted) setState(() => _notificationsLoading = false);
      }),
    );
  }

  Future<void> _loadNotificationPreferences() async {
    if (widget.plantId == null || widget.notificationStore == null) {
      if (mounted) setState(() => _notificationsLoading = false);
      return;
    }
    final preferences = await widget.notificationStore!.load(widget.plantId!);
    if (!mounted) return;
    setState(() {
      notificationSettings['Irrigação realizada'] =
          preferences.irrigationCompleted;
      notificationSettings['Luminosidade excedente'] =
          preferences.excessiveLight;
      notificationSettings['Luminosidade insuficiente'] =
          preferences.insufficientLight;
      notificationSettings['Estresse térmico'] = preferences.thermalStress;
      notificationSettings['Solo seco — hora de regar'] = preferences.drySoil;
      notificationSettings['Sugestão de nebulização'] = preferences.dryAir;
      notificationSettings['Confirmação de fim de rega manual'] =
          preferences.manualCompleted;
      notificationSettings['Trava de segurança (watchdog)'] =
          preferences.safetyWatchdog;
      lightLimit = preferences.excessiveLightLimit;
      insufficientLightLimit = preferences.insufficientLightLimit;
      thermalLimit = preferences.thermalMax;
      drySoilLimit = preferences.drySoilLimit;
      dryAirLimit = preferences.dryAirLimit;
      notificationSettings
        ..clear()
        ..addAll({
          '\u0049rriga\u00e7\u00e3o realizada': preferences.irrigationCompleted,
          'Luminosidade excedente': preferences.excessiveLight,
          'Luminosidade insuficiente': preferences.insufficientLight,
          'Estresse t\u00e9rmico': preferences.thermalStress,
          _drySoilNotificationKey: preferences.drySoil,
          _dryAirNotificationKey: preferences.dryAir,
          'Confirma\u00e7\u00e3o de fim de rega manual':
              preferences.manualCompleted,
          'Trava de seguran\u00e7a (watchdog)': preferences.safetyWatchdog,
        });
      // Remove entradas antigas geradas por uma versão com codificação
      // incorreta. As chaves originais da lista permanecem intactas.
      notificationSettings.removeWhere((key, _) => key.contains('\u00c3'));
      notificationSettings['Irriga\u00e7\u00e3o realizada'] =
          preferences.irrigationCompleted;
      notificationSettings['Luminosidade excedente'] =
          preferences.excessiveLight;
      notificationSettings['Luminosidade insuficiente'] =
          preferences.insufficientLight;
      notificationSettings['Estresse t\u00e9rmico'] = preferences.thermalStress;
      notificationSettings[_drySoilNotificationKey] = preferences.drySoil;
      notificationSettings[_dryAirNotificationKey] = preferences.dryAir;
      notificationSettings['Confirma\u00e7\u00e3o de fim de rega manual'] =
          preferences.manualCompleted;
      notificationSettings['Trava de seguran\u00e7a (watchdog)'] =
          preferences.safetyWatchdog;
      if (!isManualMode) {
        notificationSettings[_drySoilNotificationKey] = false;
        notificationSettings[_dryAirNotificationKey] = false;
      }
      _notificationsLoading = false;
    });
  }

  // ignore: unused_element
  Future<void> _saveNotificationPreferences() async {
    if (widget.plantId == null || widget.notificationStore == null) return;
    await widget.notificationStore!.save(
      widget.plantId!,
      PlantNotificationPreferences(
        irrigationCompleted:
            notificationSettings['Irrigação realizada'] ?? true,
        excessiveLight: notificationSettings['Luminosidade excedente'] ?? true,
        excessiveLightLimit: lightLimit,
        insufficientLight:
            notificationSettings['Luminosidade insuficiente'] ?? true,
        thermalStress: notificationSettings['Estresse térmico'] ?? true,
        thermalMax: thermalLimit,
        drySoil:
            isManualMode &&
            (notificationSettings[_drySoilNotificationKey] ?? true),
        drySoilLimit: drySoilLimit,
        dryAir:
            isManualMode &&
            (notificationSettings[_dryAirNotificationKey] ?? false),
        dryAirLimit: dryAirLimit,
        manualCompleted:
            notificationSettings['Confirmação de fim de rega manual'] ?? true,
        safetyWatchdog:
            notificationSettings['Trava de segurança (watchdog)'] ?? true,
      ),
    );
  }

  Future<void> _persistNotificationSettings() async {
    if (widget.plantId == null || widget.notificationStore == null) return;
    await widget.notificationStore!.save(
      widget.plantId!,
      PlantNotificationPreferences(
        irrigationCompleted:
            notificationSettings['Irriga\u00e7\u00e3o realizada'] ?? true,
        excessiveLight: notificationSettings['Luminosidade excedente'] ?? false,
        excessiveLightLimit: lightLimit,
        insufficientLight:
            notificationSettings['Luminosidade insuficiente'] ?? false,
        insufficientLightLimit: insufficientLightLimit,
        thermalStress: notificationSettings['Estresse t\u00e9rmico'] ?? false,
        thermalMax: thermalLimit,
        drySoil:
            isManualMode &&
            (notificationSettings[_drySoilNotificationKey] ?? false),
        drySoilLimit: drySoilLimit,
        dryAir:
            isManualMode &&
            (notificationSettings[_dryAirNotificationKey] ?? false),
        dryAirLimit: dryAirLimit,
        manualCompleted:
            notificationSettings['Confirma\u00e7\u00e3o de fim de rega manual'] ??
            true,
        safetyWatchdog:
            notificationSettings['Trava de seguran\u00e7a (watchdog)'] ?? true,
      ),
    );
  }

  // Mantido para futuras edições rápidas diretamente nesta tela.
  // ignore: unused_element
  Future<void> _editPlant() async {
    final popularController = TextEditingController(text: widget.plantName);
    final scientificController = TextEditingController();
    var model = 'Manjericão';
    final result = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Editar planta'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: model,
                  decoration: const InputDecoration(
                    labelText: 'Modelo identificado pela IA',
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: 'Manjericão',
                      child: Text('Manjericão'),
                    ),
                    DropdownMenuItem(value: 'Tomate', child: Text('Tomate')),
                    DropdownMenuItem(
                      value: 'Pimenteira',
                      child: Text('Pimenteira'),
                    ),
                  ],
                  onChanged: (value) => setDialogState(() => model = value!),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: popularController,
                  decoration: const InputDecoration(
                    labelText: 'Nome popular',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: scientificController,
                  decoration: const InputDecoration(
                    labelText: 'Nome científico',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(
                context,
                popularController.text.trim().isEmpty
                    ? model
                    : popularController.text.trim(),
              ),
              child: const Text('Salvar'),
            ),
          ],
        ),
      ),
    );
    popularController.dispose();
    scientificController.dispose();
    if (result != null && result.isNotEmpty) widget.onRename(result);
  }

  Future<void> _confirmDelete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Excluir planta?'),
        content: Text(
          'A configuração de ${widget.plantName} será removida do aplicativo.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (confirmed == true) await widget.onDelete();
  }

  Future<void> _confirmSignOut() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Sair da conta?'),
        content: const Text(
          'Você precisará entrar novamente para acessar suas plantas.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Sair'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    if (widget.onSignOut != null) {
      await widget.onSignOut!.call();
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Nenhuma sessão autenticada está ativa.')),
      );
    }
  }

  Future<void> _confirmClearHistory() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Limpar histórico?'),
        content: const Text(
          'Todos os registros de irrigação desta planta serão removidos.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Limpar'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      if (widget.historyStore != null && widget.plantId != null) {
        await widget.historyStore!.deleteEvents(plantId: widget.plantId!);
      }
      widget.onHistoryCleared?.call();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Histórico de irrigações limpo.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Não foi possível limpar: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(20, 24, 20, 30),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Planta',
          style: Theme.of(context).textTheme.headlineSmall
              ?.copyWith(color: _greenDark, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 16),
        _WizardCard(
          icon: Icons.local_florist_outlined,
          title: widget.plantName,
          child: FilledButton.icon(
            onPressed: widget.onEdit,
            icon: const Icon(Icons.edit_outlined),
            label: const Text('Editar planta / identificação'),
          ),
        ),
        const SizedBox(height: 14),
        _WizardCard(
          icon: Icons.memory_outlined,
          title: 'Configuração do ESP32',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.esp32WifiName.isEmpty
                    ? 'Wi-Fi configurado: não identificado'
                    : 'Wi-Fi configurado: ${widget.esp32WifiName}',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _changeWifiConnection,
                icon: const Icon(Icons.wifi),
                label: const Text('Trocar conexão Wi-Fi'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _WizardCard(
          icon: Icons.notifications_outlined,
          title: 'Notificações configuráveis',
          child: Column(
            children: _notificationsLoading
                ? [const Center(child: CircularProgressIndicator())]
                : [
                    ...notificationSettings.keys.map(
                      (label) => SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(label),
                        subtitle: _notificationSubtitle(label) == null
                            ? null
                            : Text(_notificationSubtitle(label)!),
                        value:
                            (label == _drySoilNotificationKey ||
                                label == _dryAirNotificationKey)
                            ? isManualMode && notificationSettings[label]!
                            : notificationSettings[label]!,
                        onChanged:
                            (label == _drySoilNotificationKey ||
                                    label == _dryAirNotificationKey) &&
                                !isManualMode
                            ? null
                            : (value) {
                                setState(
                                  () => notificationSettings[label] = value,
                                );
                                _persistNotificationSettings();
                              },
                      ),
                    ),
                    if (isManualMode &&
                        notificationSettings[_drySoilNotificationKey] ==
                            true) ...[
                      const Divider(),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Expanded(
                            child: Text(
                              'Alertar umidade abaixo de',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Text('${drySoilLimit.round()}%'),
                        ],
                      ),
                      Slider(
                        value: drySoilLimit,
                        min: 10,
                        max: 80,
                        divisions: 70,
                        activeColor: _green,
                        onChanged: (value) {
                          setState(() => drySoilLimit = value);
                          _persistNotificationSettings();
                        },
                      ),
                    ],
                    if (isManualMode &&
                        notificationSettings[_dryAirNotificationKey] ==
                            true) ...[
                      const Divider(),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Expanded(
                            child: Text(
                              'Alertar umidade do ar abaixo de',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Text('${dryAirLimit.round()}%'),
                        ],
                      ),
                      Slider(
                        value: dryAirLimit,
                        min: 10,
                        max: 90,
                        divisions: 80,
                        activeColor: _green,
                        onChanged: (value) {
                          setState(() => dryAirLimit = value);
                          _persistNotificationSettings();
                        },
                      ),
                    ],
                    if (notificationSettings['Estresse t\u00e9rmico'] ==
                        true) ...[
                      const Divider(),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Expanded(
                            child: Text(
                              'Limite de temperatura',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Text('${thermalLimit.round()} °C'),
                        ],
                      ),
                      Slider(
                        value: thermalLimit,
                        min: 20,
                        max: 45,
                        divisions: 25,
                        activeColor: _green,
                        onChanged: (value) {
                          setState(() => thermalLimit = value);
                          _persistNotificationSettings();
                        },
                      ),
                    ],
                    if (notificationSettings['Luminosidade insuficiente'] ==
                        true) ...[
                      const Divider(),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Expanded(
                            child: Text(
                              'Limite de luminosidade insuficiente',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Text(
                            '${insufficientLightLimit.round()}% do ideal ($_insufficientLightLux lux)',
                          ),
                        ],
                      ),
                      Slider(
                        value: insufficientLightLimit,
                        min: 0,
                        max: 100,
                        divisions: 100,
                        activeColor: _green,
                        onChanged: (value) {
                          setState(() => insufficientLightLimit = value);
                          _persistNotificationSettings();
                        },
                      ),
                    ],
                    if (notificationSettings['Luminosidade excedente'] ==
                        true) ...[
                      const Divider(),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Expanded(
                            child: Text(
                              'Limite máximo de luminosidade',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Text(
                            '${lightLimit.round()}% (${_lightPercentToLux(lightLimit)} lux)',
                          ),
                        ],
                      ),
                      Slider(
                        value: lightLimit,
                        min: 50,
                        max: 100,
                        divisions: 50,
                        activeColor: _green,
                        onChanged: (value) {
                          setState(() => lightLimit = value);
                          _persistNotificationSettings();
                        },
                      ),
                    ],
                  ],
          ),
        ),
        const SizedBox(height: 14),
        _WizardCard(
          icon: Icons.info_outline,
          title: 'Alertas automáticos do sistema',
          child: const Text(
            'Reservatório baixo, corte de emergência, status de conexão e anomalias dos sensores são avisos automáticos e não podem ser desativados aqui.',
            style: TextStyle(color: Colors.black54, height: 1.4),
          ),
        ),
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: _confirmDelete,
            style: OutlinedButton.styleFrom(foregroundColor: Colors.red),
            icon: const Icon(Icons.delete_outline),
            label: const Text('Excluir planta'),
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: _confirmClearHistory,
            style: OutlinedButton.styleFrom(foregroundColor: Colors.red),
            icon: const Icon(Icons.delete_sweep_outlined),
            label: const Text('Limpar histórico de irrigações'),
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: _confirmSignOut,
            style: OutlinedButton.styleFrom(foregroundColor: Colors.black54),
            icon: const Icon(Icons.logout),
            label: const Text('Sair'),
          ),
        ),
      ],
    ),
  );
}

class HistoryMockScreen extends StatefulWidget {
  const HistoryMockScreen({
    required this.plantName,
    required this.plants,
    this.plantId,
    this.historyStore,
    this.liveReadings = const [],
    this.liveEvents = const [],
    this.scrollController,
    required this.onPlantSelected,
    required this.onAddPlant,
    required this.onHistoryCleared,
    super.key,
  });
  final String plantName;
  final List<String> plants;
  final String? plantId;
  final SupabaseHistoryStore? historyStore;
  final List<SensorReadingRecord> liveReadings;
  final List<IrrigationEventRecord> liveEvents;
  final ScrollController? scrollController;
  final ValueChanged<String> onPlantSelected;
  final VoidCallback onAddPlant;
  final VoidCallback onHistoryCleared;

  @override
  State<HistoryMockScreen> createState() => _HistoryMockScreenState();
}

class _HistoryMockScreenState extends State<HistoryMockScreen> {
  final selectedPeriod = ValueNotifier<String>('7 dias');
  Future<List<SensorReadingRecord>>? _readingsFuture;
  Future<List<IrrigationEventRecord>>? _eventsFuture;
  String? _readingsPeriod;
  String? _eventsPeriod;
  String? _readingsPlantId;
  String? _eventsPlantId;
  int _readingsLiveCount = -1;
  int _eventsLiveCount = -1;

  String get plantName => widget.plantName;
  List<String> get plants => widget.plants;
  String? get plantId => widget.plantId;
  SupabaseHistoryStore? get historyStore => widget.historyStore;
  List<SensorReadingRecord> get liveReadings => widget.liveReadings;
  List<IrrigationEventRecord> get liveEvents => widget.liveEvents;
  ScrollController? get scrollController => widget.scrollController;
  ValueChanged<String> get onPlantSelected => widget.onPlantSelected;
  VoidCallback get onAddPlant => widget.onAddPlant;
  VoidCallback get onHistoryCleared => widget.onHistoryCleared;

  @override
  void dispose() {
    selectedPeriod.dispose();
    super.dispose();
  }

  Future<List<SensorReadingRecord>> _readingsFor(String period) {
    final shouldReload =
        _readingsFuture == null ||
        _readingsPeriod != period ||
        _readingsPlantId != plantId ||
        _readingsLiveCount != liveReadings.length;
    if (shouldReload) {
      _readingsPeriod = period;
      _readingsPlantId = plantId;
      _readingsLiveCount = liveReadings.length;
      _readingsFuture = historyStore!.listReadings(
        plantId: plantId!,
        from: DateTime.now().subtract(Duration(days: _periodDays(period))),
      );
    }
    return _readingsFuture!;
  }

  Future<List<IrrigationEventRecord>> _eventsFor(String period) {
    final shouldReload =
        _eventsFuture == null ||
        _eventsPeriod != period ||
        _eventsPlantId != plantId ||
        _eventsLiveCount != liveEvents.length;
    if (shouldReload) {
      _eventsPeriod = period;
      _eventsPlantId = plantId;
      _eventsLiveCount = liveEvents.length;
      _eventsFuture = historyStore!.listEvents(
        plantId: plantId!,
        from: DateTime.now().subtract(Duration(days: _periodDays(period))),
      );
    }
    return _eventsFuture!;
  }

  Future<void> _confirmClearHistory(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Limpar histórico?'),
        content: const Text(
          'Todos os registros de irrigação desta planta serão removidos.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('Limpar'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      if (historyStore != null && plantId != null) {
        await historyStore!.deleteEvents(plantId: plantId!);
      }
      liveEvents.clear();
      onHistoryCleared();
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Histórico de irrigações limpo.')),
      );
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Não foi possível limpar o histórico.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    key: PageStorageKey<String>('history-scroll-$plantName'),
    controller: scrollController,
    primary: false,
    child: Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 24),
          decoration: const BoxDecoration(
            color: _greenDark,
            borderRadius: BorderRadius.vertical(bottom: Radius.circular(26)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    'Histórico e sensores',
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
              Opacity(
                opacity: 0,
                child: Align(
                  alignment: Alignment.topRight,
                  heightFactor: 0,
                  child: IconButton(
                    onPressed: () => _confirmClearHistory(context),
                    tooltip: 'Limpar histórico de irrigações',
                    icon: const Icon(Icons.delete_outline, color: Colors.white),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Container(
                width: 220,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: _green,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: plantName,
                    isExpanded: true,
                    dropdownColor: _greenDark,
                    icon: const Icon(
                      Icons.keyboard_arrow_down,
                      color: Colors.white,
                    ),
                    style: const TextStyle(color: Colors.white, fontSize: 16),
                    items: [
                      ...plants.map(
                        (name) =>
                            DropdownMenuItem(value: name, child: Text(name)),
                      ),
                      const DropdownMenuItem(
                        value: '__add__',
                        child: Text('+ Adicionar planta'),
                      ),
                    ],
                    onChanged: (value) {
                      if (value == '__add__') {
                        onAddPlant();
                      } else if (value != null) {
                        onPlantSelected(value);
                      }
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
          child: Column(
            children: [
              _buildPeriodSelector(),
              const SizedBox(height: 12),
              ValueListenableBuilder<String>(
                valueListenable: selectedPeriod,
                builder: (context, period, _) => Column(
                  children: [
                    _buildSensorChart(context, period),
                    const SizedBox(height: 12),
                    _buildIrrigationEvents(period),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _buildPeriodSelector() => ValueListenableBuilder<String>(
    valueListenable: selectedPeriod,
    builder: (context, period, _) => Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.black12),
      ),
      child: Row(
        children: [
          _periodButton('24 h', period),
          _periodButton('7 dias', period),
          _periodButton('30 dias', period),
        ],
      ),
    ),
  );

  Widget _periodButton(String label, String selectedPeriod) => Expanded(
    child: InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => this.selectedPeriod.value = label,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: selectedPeriod == label
              ? const Color(0xFF0B9D68)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: selectedPeriod == label ? Colors.white : Colors.black87,
            fontWeight: selectedPeriod == label
                ? FontWeight.w800
                : FontWeight.w400,
          ),
        ),
      ),
    ),
  );

  Widget _buildSensorChart(BuildContext context, [String period = '7 dias']) {
    // O Supabase é a fonte principal do histórico. Os dados reais da sessão
    // só aparecem como fallback quando a consulta persistida falha ou ainda
    // não possui registros.
    if (historyStore == null || plantId == null) {
      return _historyLoadingCard(
        'Histórico indisponível sem uma planta salva.',
      );
    }
    return FutureBuilder<List<SensorReadingRecord>>(
      future: _readingsFor(period),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return _historyLoadingCard('Carregando leituras...');
        }
        if (snapshot.hasError) {
          if (liveReadings.isNotEmpty) {
            return _buildLiveSensorChart(context, period);
          }
          return _historyLoadingCard('Não foi possível carregar as leituras.');
        }
        final now = DateTime.now();
        final readings = (snapshot.data ?? const <SensorReadingRecord>[])
            .where((reading) => !reading.recordedAt.toLocal().isAfter(now))
            .toList();
        if (readings.isEmpty) {
          if (liveReadings.isNotEmpty) {
            return _buildLiveSensorChart(context, period);
          }
          return _historyLoadingCard(
            'Nenhuma leitura real foi enviada pelo ESP32 ainda.',
          );
        }
        return _buildSensorReadingsChart(
          context,
          readings,
          '${readings.length} leituras reais no período de $period',
        );
        // ignore: dead_code
        final latest = readings.last;
        return _historyDataCard(
          title: '${readings.length} leituras reais no período de $period',
          children: [
            _historyMetric('Solo', latest.soilMoisture, '%'),
            _historyMetric('Temperatura', latest.temperature, '°C'),
            _historyMetric('Umidade do ar', latest.airHumidity, '%'),
            _historyMetric('Luz', latest.illuminance, ' lux'),
          ],
        );
      },
    );
  }

  Widget _chartPreview(
    BuildContext context,
    List<SensorReadingRecord> readings,
    String period,
  ) => GestureDetector(
    onTap: () => _showDetailedSensorChart(context, readings, period),
    child: CustomPaint(
      painter: _LiveHistoryChartPainter(
        readings,
        divisions: _periodDivisions(period),
        period: period,
      ),
    ),
  );

  void _showDetailedSensorChart(
    BuildContext context,
    List<SensorReadingRecord> readings,
    String period,
  ) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Leituras dos sensores — $period',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(dialogContext),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              SizedBox(
                height: 320,
                width: double.infinity,
                child: AbsorbPointer(
                  child: _chartPreview(context, readings, period),
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Toque no gráfico para visualizar os detalhes dos sensores.',
                style: TextStyle(color: Colors.black54, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLiveSensorChart(BuildContext context, String period) {
    final cutoff = DateTime.now().subtract(Duration(days: _periodDays(period)));
    final readings = liveReadings
        .where((reading) => reading.recordedAt.toLocal().isAfter(cutoff))
        .where(
          (reading) => !reading.recordedAt.toLocal().isAfter(DateTime.now()),
        )
        .toList();
    if (readings.isEmpty) {
      return _historyLoadingCard('Nenhuma leitura no período.');
    }
    final latest = readings.last;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: const [BoxShadow(color: Color(0x12000000), blurRadius: 6)],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${readings.length} leituras recebidas do ESP32',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 190,
            width: double.infinity,
            child: _chartPreview(context, readings, period),
          ),
          Wrap(
            spacing: 18,
            runSpacing: 6,
            children: const [
              _ChartLegend(color: Color(0xFF20B978), label: 'Umidade do solo'),
              _ChartLegend(color: Color(0xFFFFA51B), label: 'Temperatura'),
              _ChartLegend(color: Color(0xFF287DEB), label: 'Umidade do ar'),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 18,
            runSpacing: 12,
            children: [
              _historyMetric('Solo', latest.soilMoisture, '%'),
              _historyMetric('Temperatura', latest.temperature, ' C'),
              _historyMetric('Umidade do ar', latest.airHumidity, '%'),
              _historyMetric('Luz', latest.illuminance, ' lux'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSensorReadingsChart(
    BuildContext context,
    List<SensorReadingRecord> readings,
    String title,
  ) {
    final latest = readings.last;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: const [BoxShadow(color: Color(0x12000000), blurRadius: 6)],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          SizedBox(
            height: 190,
            width: double.infinity,
            child: _chartPreview(context, readings, _periodFromTitle(title)),
          ),
          Wrap(
            spacing: 18,
            runSpacing: 6,
            children: const [
              _ChartLegend(color: Color(0xFF20B978), label: 'Umidade do solo'),
              _ChartLegend(color: Color(0xFFFFA51B), label: 'Temperatura'),
              _ChartLegend(color: Color(0xFF287DEB), label: 'Umidade do ar'),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 18,
            runSpacing: 12,
            children: [
              _historyMetric('Solo', latest.soilMoisture, '%'),
              _historyMetric('Temperatura', latest.temperature, ' C'),
              _historyMetric('Umidade do ar', latest.airHumidity, '%'),
              _historyMetric('Luz', latest.illuminance, ' lux'),
            ],
          ),
        ],
      ),
    );
  }

  // ignore: unused_element
  Widget _buildLiveSensorData(String period) {
    final readings = liveReadings;
    final latest = readings.last;
    return _historyDataCard(
      title: '${readings.length} leituras recebidas do ESP32',
      children: [
        _historyMetric('Solo', latest.soilMoisture, '%'),
        _historyMetric('Temperatura', latest.temperature, '°C'),
        _historyMetric('Umidade do ar', latest.airHumidity, '%'),
        _historyMetric('Luz', latest.illuminance, ' lux'),
      ],
    );
  }

  Widget _buildIrrigationEvents([String period = '7 dias']) {
    if (historyStore == null || plantId == null) {
      return _historyLoadingCard(
        'Histórico indisponível sem uma planta salva.',
      );
    }
    return FutureBuilder<List<IrrigationEventRecord>>(
      future: _eventsFor(period),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return _historyLoadingCard('Carregando eventos de irrigação...');
        }
        if (snapshot.hasError) {
          if (liveEvents.isNotEmpty) return _buildLiveIrrigationEvents();
          return _historyLoadingCard('Não foi possível carregar os eventos.');
        }
        final events = snapshot.data ?? const <IrrigationEventRecord>[];
        if (events.isEmpty) {
          if (liveEvents.isNotEmpty) return _buildLiveIrrigationEvents();
          return _historyLoadingCard(
            'Nenhuma irrigação real foi registrada ainda.',
          );
        }
        return Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            boxShadow: const [
              BoxShadow(color: Color(0x12000000), blurRadius: 6),
            ],
          ),
          child: Column(
            children: [
              for (final event in events)
                _HistoryEvent(
                  icon: event.status == 'completed' ? Icons.check : Icons.close,
                  color: event.status == 'completed'
                      ? const Color(0xFF149B68)
                      : Colors.redAccent,
                  time: _formatHistoryDate(event.startedAt),
                  details:
                      '${event.valve == 'valve_1' ? 'Valv1' : 'Valv2'}   •   ${event.mode}   •   ${event.durationSeconds ?? 0} s',
                  status: event.status == 'completed'
                      ? 'Concluída'
                      : (event.cancellationReason ?? 'Não concluída'),
                  failed: event.status != 'completed',
                  information: [
                    'Data e hora: ${_formatHistoryDate(event.startedAt)}',
                    'Válvula: ${event.valve == 'valve_1' ? 'Válvula 1 — Nebulização' : 'Válvula 2'}',
                    'Origem: ${event.mode}',
                    'Duração: ${event.durationSeconds ?? 0} segundos',
                    'Status: ${event.status == 'completed' ? 'Concluída' : (event.cancellationReason ?? 'Não concluída')}',
                  ],
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildLiveIrrigationEvents() => Container(
    padding: const EdgeInsets.symmetric(vertical: 8),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      boxShadow: const [BoxShadow(color: Color(0x12000000), blurRadius: 6)],
    ),
    child: Column(
      children: [
        for (final event in liveEvents)
          _HistoryEvent(
            icon: event.status == 'completed' ? Icons.check : Icons.close,
            color: event.status == 'completed'
                ? const Color(0xFF149B68)
                : Colors.redAccent,
            time: _formatHistoryDate(event.startedAt),
            details:
                '${event.valve == 'valve_1' ? 'Valv1' : 'Valv2'} • ${event.mode}',
            status: event.status == 'completed'
                ? 'Concluída'
                : (event.cancellationReason ?? 'Não concluída'),
            failed: event.status != 'completed',
            information: [
              'Data e hora: ${_formatHistoryDate(event.startedAt)}',
              'Válvula: ${event.valve == 'valve_1' ? 'Válvula 1' : 'Válvula 2'}',
              'Origem: ${event.mode}',
              'Status: ${event.status}',
            ],
          ),
      ],
    ),
  );

  Widget _historyLoadingCard(String message) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(22),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      boxShadow: const [BoxShadow(color: Color(0x12000000), blurRadius: 6)],
    ),
    child: Text(message, textAlign: TextAlign.center),
  );

  Widget _historyDataCard({
    required String title,
    required List<Widget> children,
  }) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      boxShadow: const [BoxShadow(color: Color(0x12000000), blurRadius: 6)],
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 12),
        Wrap(spacing: 18, runSpacing: 12, children: children),
      ],
    ),
  );

  Widget _historyMetric(String label, double? value, String unit) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: const TextStyle(color: Colors.black54, fontSize: 12)),
      Text(
        value == null ? '--' : '${value.toStringAsFixed(1)}$unit',
        style: const TextStyle(
          color: _green,
          fontSize: 18,
          fontWeight: FontWeight.w800,
        ),
      ),
    ],
  );

  String _formatHistoryDate(DateTime date) =>
      '${date.toLocal().day.toString().padLeft(2, '0')}/${date.toLocal().month.toString().padLeft(2, '0')} '
      '${date.toLocal().hour.toString().padLeft(2, '0')}:${date.toLocal().minute.toString().padLeft(2, '0')}';

  int _periodDays(String period) => switch (period) {
    '24 h' => 1,
    '30 dias' => 30,
    _ => 7,
  };

  int _periodDivisions(String period) => switch (period) {
    '24 h' => 24,
    '30 dias' => 30,
    _ => 7,
  };

  String _periodFromTitle(String title) => title.contains('24 h')
      ? '24 h'
      : title.contains('30 dias')
      ? '30 dias'
      : '7 dias';
}

class _LiveHistoryChartPainter extends CustomPainter {
  const _LiveHistoryChartPainter(
    this.readings, {
    required this.divisions,
    required this.period,
  });
  final List<SensorReadingRecord> readings;
  final int divisions;
  final String period;

  @override
  void paint(Canvas canvas, Size size) {
    final chart = Rect.fromLTWH(34, 12, size.width - 58, size.height - 42);
    final periodDuration = Duration(
      days: period == '24 h'
          ? 1
          : period == '30 dias'
          ? 30
          : 7,
    );
    final periodEnd = DateTime.now();
    final periodStart = periodEnd.subtract(periodDuration);
    final gridPaint = Paint()
      ..color = const Color(0xFFE5E9E7)
      ..strokeWidth = 1;
    for (var i = 0; i <= 4; i++) {
      final y = chart.top + chart.height * i / 4;
      canvas.drawLine(Offset(chart.left, y), Offset(chart.right, y), gridPaint);
    }
    for (var i = 0; i <= divisions; i++) {
      final x = chart.left + chart.width * i / divisions;
      canvas.drawLine(Offset(x, chart.top), Offset(x, chart.bottom), gridPaint);
      if (i == 0 || i == divisions || i % (divisions <= 7 ? 1 : 6) == 0) {
        final label = period == '24 h'
            ? '${i.toString().padLeft(2, '0')}h'
            : 'D${i == 0 ? 0 : i}';
        final textPainter = TextPainter(
          text: TextSpan(
            text: label,
            style: const TextStyle(fontSize: 9, color: Colors.black54),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        textPainter.paint(
          canvas,
          Offset(x - textPainter.width / 2, chart.bottom + 8),
        );
      }
    }
    for (var i = 0; i <= 4; i++) {
      final label = '${100 - i * 25}';
      final textPainter = TextPainter(
        text: TextSpan(
          text: label,
          style: const TextStyle(fontSize: 9, color: Colors.black54),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      textPainter.paint(
        canvas,
        Offset(
          chart.left - textPainter.width - 6,
          chart.top + chart.height * i / 4 - 5,
        ),
      );
    }

    void drawSeries(
      Color color,
      double? Function(SensorReadingRecord) value,
      double min,
      double max,
    ) {
      final points = <Offset>[];
      for (var i = 0; i < readings.length; i++) {
        final current = value(readings[i]);
        if (current == null) continue;
        final recordedAt = readings[i].recordedAt.toLocal();
        final elapsed = recordedAt.difference(periodStart).inMilliseconds;
        final normalizedTime = (elapsed / periodDuration.inMilliseconds).clamp(
          0.0,
          1.0,
        );
        final x = readings.length == 1
            ? chart.left + chart.width * normalizedTime
            : chart.left + chart.width * normalizedTime;
        final normalized = ((current - min) / (max - min)).clamp(0.0, 1.0);
        points.add(Offset(x, chart.bottom - normalized * chart.height));
      }
      if (points.isEmpty) return;
      final line = Paint()
        ..color = color
        ..strokeWidth = 3
        ..style = PaintingStyle.stroke;
      final path = Path()..moveTo(points.first.dx, points.first.dy);
      for (var i = 1; i < points.length; i++) {
        path.lineTo(points[i].dx, points[i].dy);
      }
      canvas.drawPath(path, line);
    }

    drawSeries(
      const Color(0xFF20B978),
      (reading) => reading.soilMoisture,
      0,
      100,
    );
    drawSeries(
      const Color(0xFFFFA51B),
      (reading) => reading.temperature,
      15,
      45,
    );
    drawSeries(
      const Color(0xFF287DEB),
      (reading) => reading.airHumidity,
      0,
      100,
    );
  }

  @override
  bool shouldRepaint(covariant _LiveHistoryChartPainter oldDelegate) =>
      oldDelegate.readings != readings ||
      oldDelegate.divisions != divisions ||
      oldDelegate.period != period;
}

class _ChartLegend extends StatelessWidget {
  const _ChartLegend({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(width: 24, height: 3, color: color),
      const SizedBox(width: 6),
      Text(label, style: const TextStyle(fontSize: 12)),
    ],
  );
}

class _HistoryEvent extends StatelessWidget {
  const _HistoryEvent({
    required this.icon,
    required this.color,
    required this.time,
    required this.details,
    required this.status,
    this.failed = false,
    this.information = const [],
  });
  final IconData icon;
  final Color color;
  final String time;
  final String details;
  final String status;
  final bool failed;
  final List<String> information;

  void _showDetails(BuildContext context) {
    final visibleInformation = information.where((item) {
      final isManual = details.toLowerCase().contains('manual');
      return !(isManual && item.toLowerCase().contains('dura'));
    }).toList();
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Detalhes da irrigação'),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView.separated(
            shrinkWrap: true,
            itemCount: visibleInformation.length,
            separatorBuilder: (_, _) => const Divider(height: 18),
            itemBuilder: (context, index) => Text(visibleInformation[index]),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Fechar'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: () => _showDetails(context),
    borderRadius: BorderRadius.circular(12),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 12,
            backgroundColor: color,
            child: Icon(icon, color: Colors.white, size: 16),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 3,
                      child: Text(
                        time,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 2,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: failed
                              ? Colors.red.withValues(alpha: .08)
                              : const Color(0xFF149B68).withValues(alpha: .10),
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Text(
                          status,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: failed
                                ? Colors.red
                                : const Color(0xFF159B69),
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  details.toLowerCase().contains('manual')
                      ? details.replaceFirst(RegExp(r'\s*[^\w]*0\s*s\s*$'), '')
                      : details,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

// ignore: unused_element
class _HistoryChartPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = const Color(0xFFE5E9E7)
      ..strokeWidth = 1;
    final chart = Rect.fromLTWH(34, 12, size.width - 58, size.height - 42);
    for (var i = 0; i <= 4; i++) {
      final y = chart.top + chart.height * i / 4;
      canvas.drawLine(Offset(chart.left, y), Offset(chart.right, y), gridPaint);
    }
    for (var i = 0; i < 7; i++) {
      final x = chart.left + chart.width * i / 6;
      canvas.drawLine(Offset(x, chart.top), Offset(x, chart.bottom), gridPaint);
      _drawText(
        canvas,
        ['16/05', '17/05', '18/05', '19/05', '20/05', '21/05', '22/05'][i],
        Offset(x - 14, chart.bottom + 8),
      );
    }
    _drawSeries(canvas, chart, [
      0.55,
      0.35,
      0.38,
      0.52,
      0.40,
      0.49,
      0.38,
    ], const Color(0xFF20B978));
    _drawSeries(canvas, chart, [
      0.70,
      0.54,
      0.35,
      0.52,
      0.58,
      0.55,
      0.50,
    ], const Color(0xFFFFA51B));
    _drawSeries(canvas, chart, [
      0.78,
      0.86,
      0.72,
      0.80,
      0.77,
      0.82,
      0.76,
    ], const Color(0xFF287DEB));
  }

  void _drawSeries(
    Canvas canvas,
    Rect chart,
    List<double> values,
    Color color,
  ) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke;
    final path = Path();
    for (var i = 0; i < values.length; i++) {
      final point = Offset(
        chart.left + chart.width * i / (values.length - 1),
        chart.top + chart.height * values[i],
      );
      if (i == 0) {
        path.moveTo(point.dx, point.dy);
      } else {
        path.lineTo(point.dx, point.dy);
      }
    }
    canvas.drawPath(path, paint);
  }

  void _drawText(Canvas canvas, String text, Offset offset) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(fontSize: 10, color: Colors.black87),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(canvas, offset);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
