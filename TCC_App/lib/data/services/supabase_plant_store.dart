import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

class ScheduleTimeInput {
  const ScheduleTimeInput({
    required this.timeOfDay,
    this.durationSeconds,
    this.valve = 'valve_2',
    this.finishMode = 'duration',
    this.soilTrigger = 35,
    this.soilHumidityTarget = 50,
  });

  final String timeOfDay;
  final int? durationSeconds;
  final String valve;
  final String finishMode;
  final double soilTrigger;
  final double soilHumidityTarget;
}

class PlantModeConfiguration {
  const PlantModeConfiguration({
    required this.frequencyDays,
    required this.scheduleTimes,
    this.finishMode = 'duration',
    this.durationSeconds = 30,
    this.soilTrigger = 35,
    this.soilHumidityTarget = 50,
  });

  final int frequencyDays;
  final List<ScheduleTimeInput> scheduleTimes;
  final String finishMode;
  final int durationSeconds;
  final double soilTrigger;
  final double soilHumidityTarget;
}

class SupabasePlantRecord {
  const SupabasePlantRecord({
    required this.id,
    required this.name,
    this.scientificName = '',
    this.photoPath,
    required this.mode,
    required this.valve2Mode,
    required this.frequencyDays,
    required this.scheduleTimes,
    required this.programmedConfiguration,
    required this.intelligentConfiguration,
    this.finishMode = 'duration',
    this.durationSeconds = 30,
    this.soilTrigger = 35,
    this.soilHumidityTarget = 50,
    this.lightIdeal = 60,
    this.manualAutomaticStop = true,
    this.manualDuration = 30,
    this.manualSafetyTime = 120,
  });

  final String id;
  final String name;
  final String scientificName;
  final String? photoPath;
  final String mode;
  final String valve2Mode;
  final String frequencyDays;
  final List<ScheduleTimeInput> scheduleTimes;
  final PlantModeConfiguration programmedConfiguration;
  final PlantModeConfiguration intelligentConfiguration;
  final String finishMode;
  final int durationSeconds;
  final double soilTrigger;
  final double soilHumidityTarget;
  final double lightIdeal;
  final bool manualAutomaticStop;
  final double manualDuration;
  final double manualSafetyTime;
}

class SupabasePlantStore {
  SupabasePlantStore(this.client);

  final SupabaseClient client;

  Future<List<SupabasePlantRecord>> listPlants() async {
    final plants = await client
        .from('plants')
        .select('id, popular_name, scientific_name, photo_path')
        .order('created_at');
    final care = await client
        .from('plant_care_configs')
        .select(
          'plant_id, irrigation_mode, valve_2_mode, manual_auto_stop, '
          'manual_duration_seconds, manual_safety_seconds, light_min',
        );
    final schedules = await client
        .from('irrigation_schedules')
        .select(
          'id, plant_id, frequency_days, finish_mode, duration_seconds, '
          'soil_humidity_target, configuration_mode',
        );
    final scheduleIds = [for (final row in schedules) row['id'] as String];
    final scheduleTimes = scheduleIds.isEmpty
        ? const <Map<String, dynamic>>[]
        : await client
              .from('irrigation_schedule_times')
              .select(
                'schedule_id, time_of_day, duration_seconds, valve, sort_order, '
                'finish_mode, soil_trigger, soil_humidity_target',
              )
              .inFilter('schedule_id', scheduleIds)
              .order('sort_order');
    final timesBySchedule = <String, List<ScheduleTimeInput>>{};
    for (final row in scheduleTimes) {
      (timesBySchedule[row['schedule_id'] as String] ??= []).add(
        ScheduleTimeInput(
          timeOfDay: row['time_of_day'] as String,
          durationSeconds: row['duration_seconds'] as int?,
          valve: row['valve'] as String? ?? 'valve_2',
          finishMode: row['finish_mode'] as String? ?? 'duration',
          soilTrigger: _number(row['soil_trigger'], 35),
          soilHumidityTarget: _number(row['soil_humidity_target'], 50),
        ),
      );
    }

    final careByPlant = <String, Map<String, dynamic>>{
      for (final row in care) row['plant_id'] as String: row,
    };
    final scheduleByPlantMode = <String, Map<String, Map<String, dynamic>>>{};
    for (final row in schedules) {
      final plantId = row['plant_id'] as String;
      final mode = row['configuration_mode']?.toString() ?? 'programmed';
      (scheduleByPlantMode[plantId] ??= {})[mode] = row;
    }

    PlantModeConfiguration configurationFrom(Map<String, dynamic>? schedule) {
      if (schedule == null) {
        return const PlantModeConfiguration(
          frequencyDays: 1,
          scheduleTimes: [],
        );
      }
      final scheduleId = schedule['id'] as String;
      final times = timesBySchedule[scheduleId] ?? const <ScheduleTimeInput>[];
      return PlantModeConfiguration(
        frequencyDays: (schedule['frequency_days'] as num?)?.toInt() ?? 1,
        scheduleTimes: times,
        finishMode: schedule['finish_mode'] as String? ?? 'duration',
        durationSeconds: (schedule['duration_seconds'] as num?)?.toInt() ?? 30,
        soilTrigger: times.isEmpty ? 35 : times.first.soilTrigger,
        soilHumidityTarget:
            (schedule['soil_humidity_target'] as num?)?.toDouble() ??
            (times.isEmpty ? 50 : times.first.soilHumidityTarget),
      );
    }

    return [
      for (final row in plants)
        () {
          final plantId = row['id'] as String;
          final programmed = configurationFrom(
            scheduleByPlantMode[plantId]?['programmed'],
          );
          final intelligent = configurationFrom(
            scheduleByPlantMode[plantId]?['intelligent'],
          );
          final intelligentWithFallback =
              scheduleByPlantMode[plantId]?['intelligent'] == null
              ? programmed
              : intelligent;
          final mode = _displayMode(careByPlant[plantId]?['irrigation_mode']);
          final active = mode == 'Inteligente'
              ? intelligentWithFallback
              : programmed;
          return SupabasePlantRecord(
            id: plantId,
            name: row['popular_name'] as String,
            scientificName: row['scientific_name'] as String? ?? '',
            photoPath: row['photo_path'] as String?,
            mode: mode,
            valve2Mode: _displayValve(careByPlant[plantId]?['valve_2_mode']),
            frequencyDays: '${active.frequencyDays}',
            scheduleTimes: active.scheduleTimes,
            programmedConfiguration: programmed,
            intelligentConfiguration: intelligentWithFallback,
            finishMode: active.finishMode,
            durationSeconds: active.durationSeconds,
            soilTrigger: active.scheduleTimes.isEmpty
                ? _number(
                    careByPlant[plantId]?['soil_trigger'],
                    active.soilTrigger,
                  )
                : active.soilTrigger,
            lightIdeal: _number(careByPlant[plantId]?['light_min'], 60),
            soilHumidityTarget: active.soilHumidityTarget,
            manualAutomaticStop:
                careByPlant[plantId]?['manual_auto_stop'] as bool? ?? true,
            manualDuration: _number(
              careByPlant[plantId]?['manual_duration_seconds'],
              30,
            ),
            manualSafetyTime: _number(
              careByPlant[plantId]?['manual_safety_seconds'],
              120,
            ),
          );
        }(),
    ];
  }

  Future<String> createPlant({
    required String name,
    String? scientificName,
    required String mode,
    required String valve2Mode,
    required int frequencyDays,
    String finishMode = 'duration',
    int durationSeconds = 30,
    double soilTrigger = 35,
    double lightIdeal = 60,
    double? soilHumidityTarget,
    List<ScheduleTimeInput> scheduleTimes = const [],
    bool manualAutomaticStop = true,
    int manualDuration = 30,
    int manualSafetyTime = 120,
  }) async {
    final row = await client
        .from('plants')
        .insert({
          'user_id': client.auth.currentUser!.id,
          'popular_name': name,
          'scientific_name': scientificName,
        })
        .select('id')
        .single();
    final plantId = row['id'] as String;
    await saveConfiguration(
      plantId: plantId,
      mode: mode,
      valve2Mode: valve2Mode,
      frequencyDays: frequencyDays,
      finishMode: finishMode,
      durationSeconds: durationSeconds,
      soilTrigger: soilTrigger,
      lightIdeal: lightIdeal,
      soilHumidityTarget: soilHumidityTarget,
      scheduleTimes: scheduleTimes,
      manualAutomaticStop: manualAutomaticStop,
      manualDuration: manualDuration,
      manualSafetyTime: manualSafetyTime,
    );
    return plantId;
  }

  Future<void> saveConfiguration({
    required String plantId,
    required String mode,
    String? configurationMode,
    required String valve2Mode,
    required int frequencyDays,
    String finishMode = 'duration',
    int durationSeconds = 30,
    double soilTrigger = 35,
    double lightIdeal = 60,
    double? soilHumidityTarget,
    List<ScheduleTimeInput> scheduleTimes = const [],
    bool manualAutomaticStop = true,
    int manualDuration = 30,
    int manualSafetyTime = 120,
  }) async {
    final storedConfigurationMode =
        configurationMode ??
        (mode == 'Inteligente' ? 'intelligent' : 'programmed');
    await client.from('plant_care_configs').upsert({
      'plant_id': plantId,
      'irrigation_mode': _databaseMode(mode),
      'valve_2_mode': _databaseValve(valve2Mode),
      'soil_trigger': soilTrigger,
      'light_min': lightIdeal,
      'manual_auto_stop': manualAutomaticStop,
      'manual_duration_seconds': manualDuration,
      'manual_safety_seconds': manualSafetyTime,
    }, onConflict: 'plant_id');
    final schedule = {
      'plant_id': plantId,
      'frequency_days': frequencyDays,
      'configuration_mode': storedConfigurationMode,
      'times_per_day': scheduleTimes.isEmpty
          ? 1
          : scheduleTimes.length.clamp(1, 6),
      'finish_mode': finishMode == 'Umidade' ? 'soil_humidity' : 'duration',
      'duration_seconds': finishMode == 'Umidade' ? null : durationSeconds,
      'soil_humidity_target': finishMode == 'Umidade'
          ? (soilHumidityTarget ?? 50)
          : null,
      'active': true,
    };
    final existingSchedule = await client
        .from('irrigation_schedules')
        .select('id')
        .eq('plant_id', plantId)
        .eq('configuration_mode', storedConfigurationMode)
        .maybeSingle();
    late final String scheduleId;
    if (existingSchedule == null) {
      final inserted = await client
          .from('irrigation_schedules')
          .insert(schedule)
          .select('id')
          .single();
      scheduleId = inserted['id'] as String;
    } else {
      await client
          .from('irrigation_schedules')
          .update(schedule)
          .eq('id', existingSchedule['id']);
      scheduleId = existingSchedule['id'] as String;
    }
    await client
        .from('irrigation_schedule_times')
        .delete()
        .eq('schedule_id', scheduleId);
    if (scheduleTimes.isNotEmpty) {
      await client.from('irrigation_schedule_times').insert([
        for (var index = 0; index < scheduleTimes.length; index++)
          {
            'schedule_id': scheduleId,
            'time_of_day': scheduleTimes[index].timeOfDay,
            'duration_seconds': scheduleTimes[index].durationSeconds,
            'valve': scheduleTimes[index].valve,
            'finish_mode': scheduleTimes[index].finishMode,
            'soil_trigger': scheduleTimes[index].finishMode == 'soil_humidity'
                ? scheduleTimes[index].soilTrigger
                : null,
            'soil_humidity_target':
                scheduleTimes[index].finishMode == 'soil_humidity'
                ? scheduleTimes[index].soilHumidityTarget
                : null,
            'sort_order': index,
          },
      ]);
    }
  }

  Future<void> renamePlant(String plantId, String name) async {
    await client
        .from('plants')
        .update({'popular_name': name})
        .eq('id', plantId);
  }

  Future<void> updateIdentification({
    required String plantId,
    String? popularName,
    String? scientificName,
    bool aiIdentified = true,
  }) async {
    final values = <String, dynamic>{'ai_identified': aiIdentified};
    if (popularName != null) values['popular_name'] = popularName;
    if (scientificName != null) values['scientific_name'] = scientificName;
    await client.from('plants').update(values).eq('id', plantId);
  }

  Future<String> uploadPlantPhoto({
    required String plantId,
    required String localPath,
  }) async {
    final file = File(localPath);
    final extension = localPath.toLowerCase().split('.').last;
    final contentType = switch (extension) {
      'png' => 'image/png',
      'webp' => 'image/webp',
      _ => 'image/jpeg',
    };
    final objectPath =
        '${client.auth.currentUser!.id}/$plantId/${DateTime.now().millisecondsSinceEpoch}.$extension';
    await client.storage
        .from('plant-photos')
        .upload(
          objectPath,
          file,
          fileOptions: FileOptions(contentType: contentType, upsert: true),
        );
    await client
        .from('plants')
        .update({'photo_path': objectPath, 'ai_identified': true})
        .eq('id', plantId);
    return objectPath;
  }

  Future<void> deletePlant(String plantId) async {
    await client.from('plants').delete().eq('id', plantId);
  }

  static String _databaseMode(String mode) => switch (mode) {
    'Manual' => 'manual',
    'Programado' => 'scheduled',
    _ => 'intelligent',
  };

  static double _number(Object? value, double fallback) =>
      value is num ? value.toDouble() : fallback;

  static String _displayMode(Object? mode) => switch (mode) {
    'manual' => 'Manual',
    'scheduled' => 'Programado',
    _ => 'Inteligente',
  };

  static String _databaseValve(String mode) => 'drip';

  static String _displayValve(Object? mode) => 'Inundação';
}
