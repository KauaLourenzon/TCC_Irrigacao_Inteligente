import 'dart:convert';
import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'supabase_plant_store.dart';

class AiPlantSuggestion {
  const AiPlantSuggestion({
    required this.popularName,
    required this.scientificName,
    required this.confidence,
    required this.lightIdeal,
    required this.frequencyDays,
    required this.scheduleTimes,
    required this.recommendedMode,
    required this.explanation,
  });

  final String popularName;
  final String scientificName;
  final double confidence;
  final double lightIdeal;
  final int frequencyDays;
  final List<ScheduleTimeInput> scheduleTimes;
  final String recommendedMode;
  final String explanation;

  factory AiPlantSuggestion.fromMap(Map<String, dynamic> map) {
    final identification = _map(map['identification']);
    final care = _map(map['care']);
    final rawSchedules = care['schedules'];
    final schedules = <ScheduleTimeInput>[];
    if (rawSchedules is List) {
      for (final raw in rawSchedules.whereType<Map>()) {
        final item = Map<String, dynamic>.from(raw);
        final time = item['time']?.toString() ?? '';
        if (!_isValidTime(time)) continue;
        final finishMode = item['finish_mode']?.toString() == 'soil_humidity'
            ? 'soil_humidity'
            : 'duration';
        schedules.add(
          ScheduleTimeInput(
            timeOfDay: time,
            durationSeconds: _positiveInt(item['duration_seconds'], 30),
            valve: item['valve']?.toString() == 'valve_1'
                ? 'valve_1'
                : 'valve_2',
            finishMode: finishMode,
            soilTrigger: _boundedNumber(item['soil_trigger'], 35),
            soilHumidityTarget: _boundedNumber(item['soil_target'], 50),
          ),
        );
      }
    }
    if (schedules.isEmpty) {
      throw const FormatException(
        'A IA nao retornou horarios de irrigacao validos.',
      );
    }

    final recommendedMode = switch (map['recommended_mode']) {
      'manual' => 'Manual',
      'scheduled' => 'Programado',
      _ => 'Inteligente',
    };

    return AiPlantSuggestion(
      popularName: _text(identification['popular_name'], 'Minha planta'),
      scientificName: _text(identification['scientific_name'], ''),
      confidence: _boundedNumber(identification['confidence'], 0),
      lightIdeal: _boundedNumber(care['light_ideal_percent'], 60),
      frequencyDays: _boundedInt(care['frequency_days'], 1, 30),
      scheduleTimes: schedules.take(6).toList(),
      recommendedMode: recommendedMode,
      explanation: _text(
        map['explanation'],
        'A configuração foi sugerida com base na identificação informada.',
      ),
    );
  }

  static Map<String, dynamic> _map(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

  static String _text(Object? value, String fallback) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? fallback : text;
  }

  static int _positiveInt(Object? value, int fallback) {
    final parsed = value is num
        ? value.toInt()
        : int.tryParse(value?.toString() ?? '');
    return parsed == null || parsed <= 0 ? fallback : parsed;
  }

  static int _boundedInt(Object? value, int fallback, int max) {
    final parsed = _positiveInt(value, fallback);
    return parsed.clamp(fallback, max);
  }

  static double _boundedNumber(Object? value, double fallback) {
    final parsed = value is num
        ? value.toDouble()
        : double.tryParse(value?.toString() ?? '');
    return (parsed ?? fallback).clamp(0, 100).toDouble();
  }

  static bool _isValidTime(String value) =>
      RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$').hasMatch(value);
}

class AiPlantService {
  AiPlantService(this.client);

  final SupabaseClient client;

  Future<AiPlantSuggestion> diagnosePlant({
    String? imagePath,
    String? popularName,
    String? scientificName,
    String potSize = 'small',
  }) async {
    final normalizedPotSize = switch (potSize) {
      'medium' => 'medium',
      'large' => 'large',
      _ => 'small',
    };
    final body = <String, dynamic>{
      'popular_name': popularName?.trim(),
      'scientific_name': scientificName?.trim(),
      'pot_size': normalizedPotSize,
    };
    if (imagePath != null && imagePath.trim().isNotEmpty) {
      final file = File(imagePath);
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) throw const FormatException('A foto está vazia.');
      if (bytes.length > 6 * 1024 * 1024) {
        throw const FormatException('A foto deve ter no máximo 6 MB.');
      }
      final extension = imagePath.toLowerCase().split('.').last;
      final mimeType = switch (extension) {
        'png' => 'image/png',
        'webp' => 'image/webp',
        _ => 'image/jpeg',
      };
      body['image_data'] = 'data:$mimeType;base64,${base64Encode(bytes)}';
    }
    final response = await client.functions.invoke(
      'identify-plant',
      body: body,
      abortSignal: Future<void>.delayed(const Duration(seconds: 45)),
    );
    if (response.data is! Map) {
      throw const FormatException('A IA retornou uma resposta inválida.');
    }
    final data = Map<String, dynamic>.from(response.data as Map);
    if (data['ok'] == false) {
      throw StateError(
        data['error']?.toString() ?? 'Não foi possível analisar a planta.',
      );
    }
    return AiPlantSuggestion.fromMap(data);
  }
}
